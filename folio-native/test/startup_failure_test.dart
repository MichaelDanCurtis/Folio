import 'dart:async';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/main.dart';

class _RecordingBinding extends AutomatedTestWidgetsFlutterBinding {
  final requests = <AppExitType>[];
  @override
  Future<AppExitResponse> exitApplication(
    AppExitType exitType, [
    int exitCode = 0,
  ]) {
    requests.add(exitType);
    return super.exitApplication(exitType, exitCode);
  }
}

void main() {
  final binding = _RecordingBinding();
  for (final engineReady in [true, false]) {
    testWidgets(
      'failed ${engineReady ? "workspace" : "engine"} startup accepts Quit without a tab host',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        binding.requests.clear();
        await tester.pumpWidget(
          StartupFailure(
            engineReady: engineReady,
            error: StateError('Example detail'),
          ),
        );
        expect(
          find.textContaining(
            engineReady ? 'open the workspace' : 'editing engine',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Example detail'), findsNothing);
        await tester.tap(find.text('Details'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Example detail'), findsOneWidget);
        await tester.tap(find.text('Quit Folio'));
        await tester.pumpAndSettle();
        expect(binding.requests, [AppExitType.cancelable]);
        Future<dynamic> platformCall(String name) async {
          final reply = Completer<ByteData?>();
          messenger.handlePlatformMessage(
            lifecycleChannel.name,
            lifecycleChannel.codec.encodeMethodCall(MethodCall(name)),
            reply.complete,
          );
          await tester.pump();
          final message = await reply.future;
          return message == null
              ? null
              : lifecycleChannel.codec.decodeEnvelope(message);
        }

        expect(await platformCall('prepareClose'), isTrue);
        expect(await platformCall('other'), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(await platformCall('prepareClose'), isNull);
      },
    );
  }
}
