import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import 'core/app_log.dart';
import 'screens/auth_screen.dart';
import 'screens/channel_screen.dart';
import 'screens/home_screen.dart';
import 'state/app_controller.dart';
import 'theme.dart';
import 'widgets/incoming_call_card.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  runZonedGuarded(
    () async {
      await AppLog.init();

      FlutterError.onError = (details) {
        AppLog.error(
          details.exception,
          details.stack,
          context: details.context?.toDescription() ?? 'flutter',
        );
        FlutterError.presentError(details);
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        // В production логов нет: не глотаем ошибку, а отдаём её
        // штатному обработчику Flutter.
        if (!AppLog.enabled) return false;
        AppLog.error(error, stack, context: 'platform');
        return true;
      };

      runApp(const VoxnicaApp());
    },
    (error, stack) {
      if (AppLog.enabled) {
        AppLog.error(error, stack, context: 'zone');
        return;
      }
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'voxnica',
          context: ErrorDescription('zone'),
        ),
      );
    },
  );
}

class VoxnicaApp extends StatefulWidget {
  const VoxnicaApp({super.key});

  @override
  State<VoxnicaApp> createState() => _VoxnicaAppState();
}

class _VoxnicaAppState extends State<VoxnicaApp> {
  late final AppController _controller;
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _controller = AppController();
    _controller.init();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'voxnica',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      navigatorKey: _navigatorKey,
      // Входящий звонок должен быть виден на любом экране, а не только
      // на домашнем — поэтому карточка живёт над Navigator.
      // Navigator не оборачиваем в ListenableBuilder: перестраивается
      // только Positioned с карточкой, иначе ломается дерево InheritedElement.
      builder: (context, child) {
        return Stack(
          children: [
            ?child,
            Positioned(
              top: 24,
              left: 0,
              right: 0,
              child: ListenableBuilder(
                listenable: _controller,
                builder: (context, _) {
                  if (_controller.incomingCall == null) {
                    return const SizedBox.shrink();
                  }
                  return Center(
                    child: IncomingCallCard(
                      controller: _controller,
                      onAccepted: () {
                        if (MediaQuery.sizeOf(context).width >= 850) {
                          return;
                        }
                        final navigator = _navigatorKey.currentState;
                        // Если пользователь уже внутри канала, второй экран
                        // не нужен — голосовая панель появится на месте.
                        if (navigator == null || navigator.canPop()) return;
                        navigator.push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                ChannelScreen(controller: _controller),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
      home: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          switch (_controller.stage) {
            case AppStage.loading:
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            case AppStage.loggedOut:
              return AuthScreen(controller: _controller);
            case AppStage.ready:
              return HomeScreen(controller: _controller);
          }
        },
      ),
    );
  }
}
