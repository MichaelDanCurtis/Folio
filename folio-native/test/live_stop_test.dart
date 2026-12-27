import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/agent.dart';

/// Opt in with an already authenticated local runtime. Only the two fixed
/// prompts below can leave this disposable workspace. No file tools are used.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'stop a live turn, reconnect, then receive a fresh streamed reply',
    () async {
      final dir = await Directory.systemTemp.createTemp('folio-stop-');
      final calls = <String>[];
      final agent = CodexAgent(
        workingDirectory: dir.path,
        onTool: (name, _) async {
          calls.add(name);
          throw StateError('No tools are needed for this check.');
        },
      );
      addTearDown(() async {
        agent.dispose();
        await dir.delete(recursive: true);
      });
      await agent.connect();
      expect(agent.signedIn, isTrue);
      await agent.send(
        'Without using tools, give a numbered checklist of ten ways '
        'to proofread a fictional office memo. Plain text only.',
      );
      expect(agent.busy, isTrue);
      final stop = agent.stop();
      expect(agent.busy, isFalse);
      await stop;
      expect(agent.messages.last.text, startsWith('Stopped.'));
      // Interrupt acknowledged by this peer. A fallback disconnect is covered
      // by the scripted peer, and must not count as a successful live response.
      expect(agent.connected, isTrue);
      agent.close();
      expect(agent.connected, isFalse);
      await agent.connect();
      expect(agent.signedIn, isTrue);
      final done = Completer<void>();
      var streamed = false;
      agent.addListener(() {
        if (agent.busy &&
            agent.messages.last.role == 'assistant' &&
            agent.messages.last.text.isNotEmpty) {
          streamed = true;
        }
        if (!agent.busy && !done.isCompleted) done.complete();
      });
      await agent.send(
        'Reply with the single word Ready and no punctuation. Do not use tools.',
      );
      await done.future.timeout(const Duration(seconds: 90));
      expect(agent.lastError, isNull);
      expect(streamed, isTrue);
      expect(agent.messages.last.text.trim().toLowerCase(), 'ready');
      expect(calls, isEmpty);
    },
    skip: !const bool.fromEnvironment('FOLIO_LIVE_TEST'),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
