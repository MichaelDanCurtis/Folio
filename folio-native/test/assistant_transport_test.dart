import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio_native/src/agent.dart';

// Use a fresh stdio process per connection. This also catches orphaned I/O
// listeners and replies sent to a replacement subprocess after cancellation.
class _TestAgent extends CodexAgent {
  _TestAgent({
    required super.workingDirectory,
    required super.onTool,
    required super.idleTimeout,
    required super.requestTimeout,
  });

  @override
  String executable() => '$workingDirectory/peer';
}

class _Server {
  _Server(this.dir);
  final Directory dir;
  final calls = <String>[];
  late final _TestAgent client;
  Completer<void>? delay;
  set mode(String value) => File('${dir.path}/mode').writeAsStringSync(value);

  List<Map> get events {
    final file = File('${dir.path}/events.jsonl');
    return file.existsSync()
        ? file.readAsLinesSync().map((line) => jsonDecode(line) as Map).toList()
        : [];
  }

  static Future<_Server> start(
    String mode, {
    Duration idle = const Duration(seconds: 4),
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final dir = await Directory.systemTemp.createTemp('folio-peer-');
    final copy = await File(
      'test/fixtures/fake_app_server.py',
    ).copy('${dir.path}/peer');
    expect((await Process.run('chmod', ['700', copy.path])).exitCode, 0);
    final server = _Server(dir)..mode = mode;
    server.client = _TestAgent(
      workingDirectory: dir.path,
      idleTimeout: idle,
      requestTimeout: timeout,
      onTool: (name, args) async {
        server.calls.add(name);
        await server.delay?.future;
        return {'ok': true};
      },
    );
    addTearDown(() async {
      server.client.dispose();
      await dir.delete(recursive: true);
    });
    return server;
  }
}

Future<void> until(bool Function() condition) async {
  final elapsed = Stopwatch()..start();
  while (!condition()) {
    if (elapsed.elapsed > const Duration(seconds: 6)) {
      fail('The requested protocol state was never reached.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Codex stdio', skip: Platform.isWindows, () {
    test(
      'connect once, match turn IDs, tolerate a completion before the response',
      () async {
        final server = await _Server.start('early');
        final agent = server.client;
        await Future.wait([agent.connect(), agent.connect()]);
        expect(agent.signedIn, isTrue);
        expect(server.events.where((e) => e['started'] == true), hasLength(1));
        expect(
          server.events.first['options'],
          containsAll([
            'app-server',
            '--stdio',
            'apps',
            'shell_tool',
            'hooks',
            'memories',
            'web_search="disabled"',
            'mcp_servers={}',
          ]),
        );
        await agent.send('first');
        await until(() => !agent.busy);
        expect(agent.messages.last.text, 'This arrived first');
        server.mode = 'normal';
        await agent.send('second');
        await until(() => !agent.busy);
        expect(agent.messages.map((m) => m.text), [
          'first',
          'This arrived first',
          'second',
          'All done',
        ]);
        expect(
          server.events.where((e) => e.containsKey('thread')),
          hasLength(1),
        );
        agent.reset();
        expect(agent.messages, isEmpty);
        expect(agent.signedIn, isTrue);
      },
    );

    test(
      'even a bad peer cannot broaden grammar access or send stale tools',
      () async {
        final server = await _Server.start('tools');
        final agent = server.client;
        await agent.send('review', proofreadOnly: true);
        await until(() => !agent.busy);
        expect(server.calls, ['read_workspace']);
        final replies = {
          for (final item in server.events)
            if (item['reply'] != null) item['reply']: item,
        };
        for (final key in [
          'range',
          'other-thread',
          'other-turn',
          'invalid-tool',
          'wrong-argument',
        ]) {
          expect(replies[key]?['accepted'], isFalse, reason: key);
        }
        expect(replies['approve']?['decision'], 'decline');
        expect(replies['allowed']?['accepted'], isTrue);
        expect(agent.messages.last.text, 'After read');
        server.mode = 'normal';
        await agent.send('general');
        await until(() => !agent.busy);
        final threads = server.events.where((e) => e['thread'] != null);
        expect(threads, hasLength(2));
        expect(threads.first['tools'], ['read_workspace', 'propose_changes']);
        expect(threads.last['tools'], contains('read_range'));
      },
    );

    for (final mode in ['startup', 'hang']) {
      test(
        'Stop while waiting for $mode releases the request and permits another one',
        () async {
          final server = await _Server.start(mode);
          final agent = server.client;
          final first = agent.send('one');
          await until(
            () => server.events.any(
              (e) =>
                  e['method'] ==
                  (mode == 'startup' ? 'thread/start' : 'turn/start'),
            ),
          );
          expect(agent.busy, isTrue);
          await agent.stop();
          await first;
          expect(agent.connected, isFalse);
          expect(agent.busy, isFalse);
          expect(agent.lastError, isNull);
          server.mode = 'normal';
          await agent.send('two');
          await until(() => !agent.busy);
          expect(agent.messages.last.text, 'All done');
          expect(
            server.events.where((e) => e['started'] == true),
            hasLength(2),
          );
        },
      );
    }

    test('Stop after streaming rejects all late events and tools', () async {
      final server = await _Server.start('waiting');
      final agent = server.client;
      await agent.send('one');
      await until(() => agent.messages.last.text == 'Waiting');
      expect(agent.reset, throwsStateError);
      await agent.send('ignored');
      final stopping = agent.stop();
      expect(agent.busy, isFalse);
      await stopping;
      final interrupt = server.events.singleWhere(
        (e) => e['interrupt'] != null,
      );
      final start = server.events.singleWhere((e) => e['turn'] != null);
      expect(interrupt['interrupt'], {
        'threadId': start['threadId'],
        'turnId': start['turn'],
      });
      expect(agent.lastError, isNull);
      expect(agent.connected, isTrue);
      expect(agent.messages, hasLength(3));
      expect(agent.messages.last.text, startsWith('Stopped.'));
      expect(server.calls, isEmpty);
      server.mode = 'normal';
      await agent.send('another');
      await until(() => !agent.busy);
      expect(agent.messages.last.text, 'All done');
      expect(server.events.where((e) => e['thread'] != null), hasLength(2));
    });

    test('a tool returning after Stop cannot write to a new session', () async {
      final server = await _Server.start('pending-tool');
      final agent = server.client;
      server.delay = Completer<void>();
      await agent.send('read');
      await until(() => server.calls.isNotEmpty);
      await agent.stop();
      agent.close();
      server.mode = 'normal';
      await agent.connect();
      server.delay!.complete();
      await agent.send('new');
      await until(() => !agent.busy);
      expect(server.events.any((e) => e['reply'] == 'pending'), isFalse);
    });

    test('a server ignoring interrupt is disconnected', () async {
      final server = await _Server.start('ignored-interrupt');
      final agent = server.client;
      await agent.send('one');
      await agent.stop();
      expect(agent.busy, isFalse);
      expect(agent.connected, isFalse);
      expect(agent.lastError, isNull);
    });

    for (final mode in [
      'lost',
      'waiting',
      'hang',
      'invalid',
      'reject',
      'failed',
      'anonymous',
    ]) {
      test(
        'recover after $mode with no automatic resend or leaked diagnostics',
        () async {
          final server = await _Server.start(
            mode,
            idle: const Duration(milliseconds: 200),
            timeout: Duration(milliseconds: mode == 'hang' ? 650 : 4000),
          );
          final agent = server.client;
          try {
            await agent.send('attempt');
          } on StateError catch (e) {
            expect(e.message, isNot(contains('PRIVATE')));
          }
          await until(() => !agent.busy);
          expect(agent.lastError, isNotNull);
          expect(agent.lastError, isNot(contains('PRIVATE')));
          expect(
            agent.messages.map((m) => m.text).join(' '),
            isNot(contains('PRIVATE')),
          );
          if (mode == 'anonymous') {
            expect(agent.lastError, contains('sign in'));
          }
          if (mode == 'waiting' || mode == 'hang') {
            expect(agent.lastError, contains('stopped responding'));
          }
          if (mode != 'failed') expect(agent.connected, isFalse);
          expect(
            server.events.where((e) => e['turn'] != null).length,
            lessThanOrEqualTo(1),
          );
          server.mode = 'normal';
          await agent.send('retry');
          await until(() => !agent.busy);
          expect(agent.lastError, isNull);
          expect(agent.messages.last.text, 'All done');
        },
      );
    }
  });
}
