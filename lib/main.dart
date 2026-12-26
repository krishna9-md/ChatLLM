import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/services/background_lock_service.dart';
import 'core/theme/cli_theme.dart';
import 'features/chat/views/chat_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  BackgroundLockService.initialize();
  runApp(
    const ProviderScope(
      child: ChatLLMApp(),
    ),
  );
}

class ChatLLMApp extends ConsumerWidget {
  const ChatLLMApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTheme = ref.watch(cliThemeProvider);
    CliTheme.current = activeTheme;
    final themeData = activeTheme.toThemeData();

    return MaterialApp(
      title: 'ChatLLM',
      debugShowCheckedModeBanner: false,
      theme: themeData,
      darkTheme: themeData,
      themeMode: ThemeMode.dark,
      home: const ChatScreen(),
    );
  }
}
