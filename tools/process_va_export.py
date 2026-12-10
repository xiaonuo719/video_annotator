#!/usr/bin/env python3
"""
PC Companion Workflow Script for `video_annotator`.

Bridges offline mobile annotations (.zip bundle / .va / .json / legacy .txt) to:
  1. High-accuracy cloud ASR re-transcription on raw `recordings/*.wav` (optional)
  2. LLM ADAS-domain terminology correction (optional)
  3. `data.md`            -> ready for `auto-driving-copywriter` (Feishu / review script)
  4. `timeline_index.md`  -> ready for `adas-review-editing/scripts/extract_script_subclips.py`
  5. `resolve_markers.csv`-> ready for DaVinci Resolve Media Pool / Edit Index
  6. `--apply-resolve`    -> directly adds colored Clip Markers in local DaVinci Resolve

Pure Python standard library (zero pip dependencies required).

Examples:
  # Convert one or more phone export zip bundles into downstream artifacts:
  python tools/process_va_export.py cross_city_bundle.zip city_bundle.zip -o ./out

  # Re-transcribe WAVs via SiliconFlow SenseVoice + polish ADAS terms via LLM:
  set ASR_API_KEY=sk-xxx
  set ASR_API_BASE=https://api.siliconflow.cn/v1/audio/transcriptions
  set ASR_MODEL=FunAudioLLM/SenseVoiceSmall
  set LLM_API_KEY=sk-xxx
  set LLM_API_BASE=https://api.deepseek.com/v1/chat/completions
  set LLM_MODEL=deepseek-chat
  python tools/process_va_export.py bundle.zip --retranscribe --polish -o ./out
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import re
import sys
import tempfile
import urllib.error
import urllib.request
import uuid
import zipfile
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

ADAS_ASR_PROMPT = (
    "简体中文。智驾测评实测记录：压实线、斑马线、避让、绕行、雪糕桶、施工路段、"
    "龟速行驶、左转路口、右转车道、汇入高架、幽灵刹车、鬼探头、加塞、博弈、接管、"
    "NOA、LCC、AEB、红绿灯识别。"
)


@dataclass
class ClipRecord:
    clip_id: str
    start_ms: int
    end_ms: int
    mark_ms: int
    clip_type: str  # 接管 | 亮点 | 不足
    index: int
    remark: str
    raw_remark: str
    video_tag: str
    route_type: str
    audio_file: Optional[Path] = None


@dataclass
class ProjectBundle:
    name: str
    vehicle_name: str
    route_type: str
    video_tag: str
    time_offset_ms: int
    created_at: str
    clips: List[ClipRecord] = field(default_factory=list)


def ms_to_hms(ms: int) -> str:
    ms = max(0, ms)
    sec = ms // 1000
    h, rem = divmod(sec, 3600)
    m, s = divmod(rem, 60)
    return f"{h:02d}:{m:02d}:{s:02d}"


def ms_to_short(ms: int) -> str:
    ms = max(0, ms)
    sec = ms // 1000
    h, rem = divmod(sec, 3600)
    m, s = divmod(rem, 60)
    return f"{h:02d}:{m:02d}:{s:02d}" if h > 0 else f"{m:02d}:{s:02d}"


def sec_to_smpte(seconds: float, fps: float = 60.0) -> str:
    seconds = max(0.0, seconds)
    total_frames = int(round(seconds * fps))
    fps_int = int(round(fps))
    frames = total_frames % fps_int
    total_sec = total_frames // fps_int
    s = total_sec % 60
    m = (total_sec // 60) % 60
    h = total_sec // 3600
    return f"{h:02d}:{m:02d}:{s:02d}:{frames:02d}"


def parse_hms_to_ms(hms: str) -> int:
    parts = [int(p) for p in hms.strip().split(":")]
    if len(parts) == 3:
        return (parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000
    if len(parts) == 2:
        return (parts[0] * 60 + parts[1]) * 1000
    raise ValueError(f"Unsupported timestamp: {hms}")


def clean_asr_text(text: str) -> str:
    t = text.strip()
    t = re.sub(r"<\|[^|>]+\|>", "", t)
    t = re.sub(r"(\([^)]{1,12}\)|（[^）]{1,12}）)\1+", "", t)
    t = re.sub(r"(.{2,8}?)\1{2,}", r"\1", t)
    return re.sub(r"\s+", " ", t).strip()


def normalize_video_tag(raw_tag: str, default: str = "A") -> str:
    tag = re.sub(r"^\s*视频\s*", "", (raw_tag or "").strip()).strip()
    return tag or default


def _one_line(text: str) -> str:
    return re.sub(r"[\r\n]+", " ", text or "").strip()


def _sort_and_reindex(clips: List[ClipRecord]) -> None:
    clips.sort(key=lambda c: c.mark_ms)
    counters: Dict[str, int] = {}
    for c in clips:
        counters[c.clip_type] = counters.get(c.clip_type, 0) + 1
        c.index = counters[c.clip_type]


# ==================== Loaders ====================


def load_json_project(
    json_path: Path,
    recordings_root: Optional[Path] = None,
    default_vehicle: str = "",
    default_route: str = "城区",
    default_video_tag: str = "A",
) -> ProjectBundle:
    data = json.loads(json_path.read_text(encoding="utf-8-sig"))
    name = data.get("name") or json_path.stem
    vehicle = (data.get("vehicleName") or "").strip() or default_vehicle
    route_type = (data.get("routeType") or "").strip() or default_route
    video_tag = normalize_video_tag(data.get("videoTag") or "", default=default_video_tag)
    offset_ms = int(data.get("timeOffsetMs") or 0)
    created_at = data.get("createdAt") or datetime.now().isoformat()

    clips: List[ClipRecord] = []

    for item in data.get("clips", []):
        ctype = item.get("type", "不足")
        start_ms = int(item.get("startMs", 0))
        end_ms = int(item.get("endMs", start_ms))
        raw_mark = item.get("markMs")
        mark_ms = int(raw_mark) if raw_mark is not None else ((start_ms + end_ms) // 2)
        remark = clean_asr_text(item.get("remark") or "")
        raw_remark = item.get("rawRemark") or remark

        audio_file: Optional[Path] = None
        raw_audio = item.get("audioPath")
        if raw_audio:
            fname = Path(str(raw_audio).replace("\\", "/")).name
            candidates = []
            if recordings_root:
                candidates.append(recordings_root / fname)
                candidates.append(recordings_root / "recordings" / fname)
            candidates.append(json_path.parent / "recordings" / fname)
            candidates.append(json_path.parent / "recordings" / name / fname)
            for cand in candidates:
                if cand.exists():
                    audio_file = cand
                    break

        clips.append(
            ClipRecord(
                clip_id=item.get("id") or str(uuid.uuid4()),
                start_ms=max(0, start_ms + offset_ms),
                end_ms=max(0, end_ms + offset_ms),
                mark_ms=max(0, mark_ms + offset_ms),
                clip_type=ctype,
                index=0,
                remark=remark,
                raw_remark=raw_remark,
                video_tag=video_tag,
                route_type=route_type,
                audio_file=audio_file,
            )
        )

    _sort_and_reindex(clips)
    return ProjectBundle(
        name=name,
        vehicle_name=vehicle,
        route_type=route_type,
        video_tag=video_tag,
        time_offset_ms=offset_ms,
        created_at=created_at,
        clips=clips,
    )


def load_legacy_txt(
    txt_path: Path, vehicle: str = "", route_type: str = "城区", video_tag: str = "A"
) -> ProjectBundle:
    """Loads legacy `HH:MM:SS,HH:MM:SS,类型 #N — 备注` format."""
    line_re = re.compile(
        r"^\s*(\d{2}:\d{2}:\d{2})\s*,\s*(\d{2}:\d{2}:\d{2})\s*,\s*(接管|亮点|不足)\s*#\d+(?:\s*[—\-]+\s*(.*))?$"
    )
    norm_tag = normalize_video_tag(video_tag, default="A")
    clips: List[ClipRecord] = []

    for raw_line in txt_path.read_text(encoding="utf-8-sig").splitlines():
        m = line_re.match(raw_line.strip())
        if not m:
            continue
        start_ms = parse_hms_to_ms(m.group(1))
        end_ms = parse_hms_to_ms(m.group(2))
        ctype = m.group(3)
        raw_remark = (m.group(4) or "").strip()
        remark = clean_asr_text(raw_remark)
        clips.append(
            ClipRecord(
                clip_id=str(uuid.uuid4()),
                start_ms=start_ms,
                end_ms=end_ms,
                mark_ms=(start_ms + end_ms) // 2,
                clip_type=ctype,
                index=0,
                remark=remark,
                raw_remark=raw_remark,
                video_tag=norm_tag,
                route_type=route_type,
            )
        )

    _sort_and_reindex(clips)
    return ProjectBundle(
        name=txt_path.stem,
        vehicle_name=vehicle,
        route_type=route_type,
        video_tag=norm_tag,
        time_offset_ms=0,
        created_at=datetime.now().isoformat(),
        clips=clips,
    )


def load_input(
    input_path: Path,
    temp_dirs: List[tempfile.TemporaryDirectory],
    default_vehicle: str,
    default_route: str,
    default_video_tag: str,
) -> ProjectBundle:
    if input_path.is_dir():
        for candidate in ("project.json", f"{input_path.name}.va"):
            p = input_path / candidate
            if p.exists():
                return load_json_project(
                    p,
                    recordings_root=input_path,
                    default_vehicle=default_vehicle,
                    default_route=default_route,
                    default_video_tag=default_video_tag,
                )
        va_files = sorted(input_path.glob("*.va")) + sorted(input_path.glob("*.json"))
        if va_files:
            return load_json_project(
                va_files[0],
                recordings_root=input_path,
                default_vehicle=default_vehicle,
                default_route=default_route,
                default_video_tag=default_video_tag,
            )
        # Fallback for archives with a nested top-level folder
        nested = (
            sorted(input_path.rglob("project.json"))
            + sorted(input_path.rglob("*.va"))
            + sorted(input_path.rglob("*.json"))
        )
        if nested:
            return load_json_project(
                nested[0],
                recordings_root=nested[0].parent,
                default_vehicle=default_vehicle,
                default_route=default_route,
                default_video_tag=default_video_tag,
            )
        raise FileNotFoundError(f"No project.json or .va found in {input_path}")

    suffix = input_path.suffix.lower()
    if suffix == ".zip":
        td = tempfile.TemporaryDirectory(prefix="va_bundle_")
        temp_dirs.append(td)
        extract_dir = Path(td.name)
        with zipfile.ZipFile(input_path, "r") as zf:
            zf.extractall(extract_dir)
        return load_input(
            extract_dir, temp_dirs, default_vehicle, default_route, default_video_tag
        )
    if suffix in (".va", ".json"):
        return load_json_project(
            input_path,
            default_vehicle=default_vehicle,
            default_route=default_route,
            default_video_tag=default_video_tag,
        )
    if suffix == ".txt":
        return load_legacy_txt(
            input_path,
            vehicle=default_vehicle,
            route_type=default_route,
            video_tag=default_video_tag,
        )
    raise ValueError(f"Unsupported input file: {input_path}")


# ==================== Cloud ASR & LLM Polish (stdlib HTTP) ====================


def transcribe_wav_via_api(
    wav_path: Path, api_key: str, api_base: str, model: str
) -> Optional[str]:
    boundary = f"----va_{uuid.uuid4().hex}"
    body = bytearray()

    def add_field(name: str, value: str) -> None:
        body.extend(f"--{boundary}\r\n".encode("utf-8"))
        body.extend(
            f'Content-Disposition: form-data; name="{name}"\r\n\r\n'.encode("utf-8")
        )
        body.extend(value.encode("utf-8"))
        body.extend(b"\r\n")

    add_field("model", model)
    add_field("language", "zh")
    add_field("prompt", ADAS_ASR_PROMPT)

    body.extend(f"--{boundary}\r\n".encode("utf-8"))
    body.extend(
        f'Content-Disposition: form-data; name="file"; filename="{wav_path.name}"\r\n'.encode(
            "utf-8"
        )
    )
    body.extend(b"Content-Type: audio/wav\r\n\r\n")
    body.extend(wav_path.read_bytes())
    body.extend(f"\r\n--{boundary}--\r\n".encode("utf-8"))

    req = urllib.request.Request(
        api_base,
        data=bytes(body),
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": f"multipart/form-data; boundary={boundary}",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
            return clean_asr_text(payload.get("text", ""))
    except Exception as exc:
        print(f"  [WARN] ASR API failed for {wav_path.name}: {exc}", file=sys.stderr)
        return None


def polish_clips_via_llm(
    clips: List[ClipRecord], api_key: str, api_base: str, model: str
) -> None:
    if not clips:
        return
    items = [
        {"i": idx, "type": c.clip_type, "text": c.remark or c.raw_remark}
        for idx, c in enumerate(clips)
        if (c.remark or c.raw_remark).strip()
    ]
    if not items:
        return

    system_prompt = (
        "你是汽车智驾测评语音记录纠错助手。用户提供车内实测口述的语音识别原文（含风噪导致的同音错字）。"
        "请结合中国智驾测评语境（压实线、斑马线、避让、绕行、雪糕桶、施工路段、龟速车、左转/右转路口、"
        "汇入高架、幽灵刹车、鬼探头、加塞、博弈、接管、红绿灯识别等），将每条文本纠正为通顺、准确的简体中文。"
        "严格保留原意，不要杜撰不存在的细节，也不要输出多余解释。"
        '返回 JSON 对象：{"items": [{"i": 0, "text": "纠错后文本"}, ...]}。'
    )

    payload = {
        "model": model,
        "temperature": 0.1,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": json.dumps(items, ensure_ascii=False)},
        ],
    }

    req = urllib.request.Request(
        api_base,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=90) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            content = data["choices"][0]["message"]["content"]
            parsed = json.loads(content)
            for row in parsed.get("items", []):
                i = int(row["i"])
                fixed = str(row.get("text", "")).strip()
                if 0 <= i < len(clips) and fixed:
                    clips[i].remark = fixed
    except Exception as exc:
        print(f"  [WARN] LLM polish failed: {exc}", file=sys.stderr)


# ==================== Exporters ====================


def build_data_md(bundles: List[ProjectBundle], vehicle_override: str = "") -> str:
    vehicle = vehicle_override or next(
        (b.vehicle_name for b in bundles if b.vehicle_name), "未填写车型"
    )
    date_str = datetime.now().strftime("%Y%m%d")

    lines: List[str] = [
        f"# 车型：{vehicle}",
        f"# 测试日期：{date_str}",
        "",
    ]

    # Group takeovers by route type (matching auto-driving-copywriter data.md schema)
    routes_seen: List[str] = []
    for b in bundles:
        if b.route_type not in routes_seen:
            routes_seen.append(b.route_type)

    for route in routes_seen:
        route_takeovers = [
            c for b in bundles if b.route_type == route for c in b.clips if c.clip_type == "接管"
        ]
        lines.append(f"## {route}路线接管情况")
        lines.append(f"（共 {len(route_takeovers)} 次）")
        for idx, c in enumerate(route_takeovers, 1):
            tc = ms_to_short(c.mark_ms)
            lines.append(
                f"- 第{idx}次（视频 {c.video_tag}，{tc}）：{_one_line(c.remark) or '（无语音备注）'}"
            )
        lines.append("")

    all_highlights = [c for b in bundles for c in b.clips if c.clip_type == "亮点"]
    lines.append("## 亮点情况")
    lines.append(f"（共 {len(all_highlights)} 次）")
    for idx, c in enumerate(all_highlights, 1):
        tc = ms_to_short(c.mark_ms)
        lines.append(
            f"- 亮点 #{idx}（{c.route_type} / 视频 {c.video_tag}，{tc}）：{_one_line(c.remark) or '（无语音备注）'}"
        )
    lines.append("")

    all_issues = [c for b in bundles for c in b.clips if c.clip_type == "不足"]
    lines.append("## 其他和不足")
    lines.append(f"（共 {len(all_issues)} 次）")
    for idx, c in enumerate(all_issues, 1):
        tc = ms_to_short(c.mark_ms)
        lines.append(
            f"- 不足 #{idx}（{c.route_type} / 视频 {c.video_tag}，{tc}）：{_one_line(c.remark) or '（无语音备注）'}"
        )
    lines.append("")
    return "\n".join(lines)


def build_timeline_index_md(bundles: List[ProjectBundle]) -> str:
    """Generates Markdown compatible with adas-review-editing/scripts/extract_script_subclips.py."""
    lines: List[str] = ["# 智驾实拍 B-roll 时间码索引", ""]
    for b in bundles:
        lines.append(f"视频 {b.video_tag}")
        for c in b.clips:
            tc = ms_to_short(c.mark_ms)
            lines.append(f"{tc}, [{c.clip_type} #{c.index}] {_one_line(c.remark) or '（无备注）'}")
        lines.append("")
    return "\n".join(lines)


def write_resolve_csv(
    bundles: List[ProjectBundle], out_path: Path, fps: float = 60.0
) -> None:
    with out_path.open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["Record In", "Record Out", "Color", "Name", "Notes", "Video"])
        for b in bundles:
            for c in b.clips:
                sec = c.mark_ms / 1000.0
                color = (
                    "Red"
                    if c.clip_type == "接管"
                    else "Green"
                    if c.clip_type == "亮点"
                    else "Blue"
                )
                writer.writerow(
                    [
                        sec_to_smpte(sec, fps),
                        sec_to_smpte(sec + 1.0 / fps, fps),
                        color,
                        f"{c.clip_type} #{c.index}",
                        _one_line(c.remark),
                        f"视频 {c.video_tag}",
                    ]
                )


def apply_markers_to_resolve(bundles: List[ProjectBundle]) -> None:
    sys.path.append(
        r"C:\ProgramData\Blackmagic Design\DaVinci Resolve\Support\Developer\Scripting\Modules"
    )
    import DaVinciResolveScript as dvr  # type: ignore

    resolve = dvr.scriptapp("Resolve")
    if not resolve:
        print("ERROR: Could not connect to local DaVinci Resolve.", file=sys.stderr)
        sys.exit(1)

    proj = resolve.GetProjectManager().GetCurrentProject()
    mp = proj.GetMediaPool()

    clips_map: Dict[str, Any] = {}

    def walk(folder: Any) -> None:
        for clip in folder.GetClipList() or []:
            stem = os.path.splitext(clip.GetName())[0].upper()
            clips_map[stem] = clip
        for sf in folder.GetSubFolderList() or []:
            walk(sf)

    walk(mp.GetRootFolder())

    added = 0
    total = 0
    for b in bundles:
        for c in b.clips:
            total += 1
            media_clip = clips_map.get(c.video_tag.upper())
            if not media_clip:
                print(f"  [SKIP] Clip '{c.video_tag}' not found in Media Pool.")
                continue
            fps = float(media_clip.GetClipProperty("FPS") or 60.0)
            frame_id = max(0, int(round((c.mark_ms / 1000.0) * fps)))
            color = (
                "Red"
                if c.clip_type == "接管"
                else "Green"
                if c.clip_type == "亮点"
                else "Blue"
            )
            if media_clip.AddMarker(
                frame_id,
                color,
                f"{c.clip_type} #{c.index}@{ms_to_short(c.mark_ms)}",
                c.remark,
                1,
            ):
                added += 1

    print(f"Added {added}/{total} Clip Markers in DaVinci Resolve Media Pool.")


# ==================== CLI ====================


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Process video_annotator exports for ADAS copywriting & DaVinci Resolve editing."
    )
    parser.add_argument(
        "inputs",
        nargs="+",
        help="Input .zip bundle(s), .va/.json file(s), folder(s), or legacy .txt file(s)",
    )
    parser.add_argument("-o", "--output", default="./va_output", help="Output directory")
    parser.add_argument("--vehicle", default="", help="Override vehicle name")
    parser.add_argument("--route", default="城区", help="Default route type for legacy TXT")
    parser.add_argument("--video-tag", default="A", help="Default video tag for legacy TXT")
    parser.add_argument("--fps", type=float, default=60.0, help="Resolve CSV FPS (default 60)")
    parser.add_argument(
        "--retranscribe",
        action="store_true",
        help="Re-transcribe bundled WAVs using ASR_API_KEY / ASR_API_BASE / ASR_MODEL",
    )
    parser.add_argument(
        "--polish",
        action="store_true",
        help="Correct ADAS terminology using LLM_API_KEY / LLM_API_BASE / LLM_MODEL",
    )
    parser.add_argument(
        "--apply-resolve",
        action="store_true",
        help="Directly add Clip Markers to local DaVinci Resolve Media Pool",
    )
    args = parser.parse_args()

    temp_dirs: List[tempfile.TemporaryDirectory] = []
    try:
        bundles: List[ProjectBundle] = []
        for raw_in in args.inputs:
            p = Path(raw_in).resolve()
            bundle = load_input(p, temp_dirs, args.vehicle, args.route, args.video_tag)
            bundles.append(bundle)
            print(
                f"Loaded {p.name}: {len(bundle.clips)} clips "
                f"(vehicle={bundle.vehicle_name or 'N/A'}, route={bundle.route_type}, video={bundle.video_tag})"
            )

        if args.retranscribe:
            asr_key = os.environ.get("ASR_API_KEY", "").strip()
            asr_base = os.environ.get(
                "ASR_API_BASE", "https://api.siliconflow.cn/v1/audio/transcriptions"
            ).strip()
            asr_model = os.environ.get(
                "ASR_MODEL", "FunAudioLLM/SenseVoiceSmall"
            ).strip()
            if not asr_key:
                print("ERROR: --retranscribe requires ASR_API_KEY env var.", file=sys.stderr)
                sys.exit(1)
            for b in bundles:
                for c in b.clips:
                    if c.audio_file and c.audio_file.exists():
                        print(f"  Re-transcribing {c.audio_file.name} ...")
                        new_text = transcribe_wav_via_api(
                            c.audio_file, asr_key, asr_base, asr_model
                        )
                        if new_text:
                            c.raw_remark = new_text
                            c.remark = new_text

        if args.polish:
            llm_key = os.environ.get("LLM_API_KEY", "").strip()
            llm_base = os.environ.get(
                "LLM_API_BASE", "https://api.deepseek.com/v1/chat/completions"
            ).strip()
            llm_model = os.environ.get("LLM_MODEL", "deepseek-chat").strip()
            if not llm_key:
                print("ERROR: --polish requires LLM_API_KEY env var.", file=sys.stderr)
                sys.exit(1)
            all_clips = [c for b in bundles for c in b.clips]
            print(f"Polishing {len(all_clips)} clips via {llm_model} ...")
            polish_clips_via_llm(all_clips, llm_key, llm_base, llm_model)

        out_dir = Path(args.output).resolve()
        out_dir.mkdir(parents=True, exist_ok=True)

        data_md_path = out_dir / "data.md"
        data_md_path.write_text(
            build_data_md(bundles, vehicle_override=args.vehicle), encoding="utf-8"
        )

        index_md_path = out_dir / "timeline_index.md"
        index_md_path.write_text(build_timeline_index_md(bundles), encoding="utf-8")

        csv_path = out_dir / "resolve_markers.csv"
        write_resolve_csv(bundles, csv_path, fps=args.fps)

        print(f"\nExported workflow artifacts to: {out_dir}")
        print(f"  - {data_md_path.name}         (for auto-driving-copywriter / Feishu)")
        print(f"  - {index_md_path.name} (for adas-review-editing/scripts/extract_script_subclips.py)")
        print(f"  - {csv_path.name}  (for DaVinci Resolve)")

        if args.apply_resolve:
            apply_markers_to_resolve(bundles)
    finally:
        for td in temp_dirs:
            td.cleanup()


if __name__ == "__main__":
    main()
