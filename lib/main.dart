import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;
import 'pages/main_screen.dart';
import 'state/app_state.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    sherpa_onnx.initBindings();
  } catch (e) {
    debugPrint('sherpa_onnx.initBindings skipped: $e');
  }
  runApp(const VideoAnnotatorApp());
}

class VideoAnnotatorApp extends StatelessWidget {
  const VideoAnnotatorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) {
        final state = AppState();
        state.loadSettings().then((_) => state.checkModelStatus());
        state.setupVolumeButtons();
        return state;
      },
      child: MaterialApp(
        title: '视频标注工具',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF1976D2),
            brightness: Brightness.light,
          ),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF1976D2),
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
        ),
        themeMode: ThemeMode.system,
        home: const MainScreen(),
      ),
    );
  }
}
