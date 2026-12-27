import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/deadlock/deadlock_manager.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_installer.dart';
import 'package:modlinq/services/marketplace_queue.dart';

/// Sends [body], or only its first bytes and then nothing while [stall].
class _Server {
  final HttpServer _server;
  final Uint8List body;
  final bool stall;
  final Completer<void> asked = Completer<void>();
  final Completer<void> _hold = Completer<void>();

  _Server(this._server, this.body, this.stall) {
    // The client hangs up on purpose; that is not a test failure.
    _server.listen((request) => _handle(request).catchError((_) {}));
  }

  static Future<_Server> start(Uint8List body, {bool stall = false}) async =>
      _Server(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        body,
        stall,
      );

  String get url => 'http://${_server.address.host}:${_server.port}/dl';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response..contentLength = body.length;
    if (stall) {
      response.add(body.sublist(0, 1000));
      await response.flush();
      if (!asked.isCompleted) asked.complete();
      await _hold.future;
      return;
    }
    response.add(body);
    await response.close();
    if (!asked.isCompleted) asked.complete();
  }

  Future<void> close() async {
    if (!_hold.isCompleted) _hold.complete();
    final _ = await _server.close(force: true);
  }
}

/// Cancelling a marketplace install: the work stops, the temp folder goes
/// and the library never sees half a mod.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late Directory temp;
  late String library;
  late ConfigService config;
  late DeadlockModManager manager;
  final servers = <_Server>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('marketplace_cancel_');
    temp = Directory(p.join(tmp.path, 'temp'))..createSync();
    library = p.join(tmp.path, 'library');
    final game = p.join(tmp.path, 'Deadlock');
    File(
      p.join(game, 'game', 'citadel', 'gameinfo.gi'),
    ).createSync(recursive: true);

    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
    await config.setDeadlockGamePath(game);
    await config.setDeadlockLibraryPath(library);
    manager = DeadlockModManager.fromConfig(config)!;
  });

  tearDown(() async {
    for (final server in servers) {
      await server.close();
    }
    servers.clear();
    tmp.deleteSync(recursive: true);
  });

  Uint8List zip(int files) {
    final archive = Archive()
      ..add(ArchiveFile.string('Skin/skin_dir.vpk', 'new'));
    for (var i = 0; i < files; i++) {
      archive.add(
        ArchiveFile.bytes('Skin/$i.txt', List.filled(20000, i % 251)),
      );
    }
    return ZipEncoder().encodeBytes(archive);
  }

  Future<_Server> serve(Uint8List body, {bool stall = false}) async {
    final server = await _Server.start(body, stall: stall);
    servers.add(server);
    return server;
  }

  MarketplaceJob job(_Server server, {String? replaces}) => MarketplaceJob(
    mod: const GameBananaMod(
      id: 7,
      name: 'Mina Coat',
      author: '',
      profileUrl: '',
      hasFiles: true,
    ),
    file: GameBananaFile(name: 'skin.zip', size: 1, downloadUrl: server.url),
    gameKey: 'deadlock',
    replaces: replaces,
    cancel: MarketplaceCancel(),
  );

  /// Runs the install with the system temp folder inside this test's own.
  Future<String> install(MarketplaceJob job) => IOOverrides.runZoned(
    () => MarketplaceInstaller(config: config).install(job, (_) {}),
    getSystemTempDirectory: () => temp,
  );

  void expectNothingLeft() {
    expect(temp.listSync(), isEmpty);
    expect(manager.listMods(), isEmpty);
    expect(config.marketplaceInstalls('deadlock'), isEmpty);
  }

  test('a stalled download stops at once and leaves nothing', () async {
    final server = await serve(zip(200), stall: true);
    final running = job(server);

    final pending = expectLater(install(running), throwsStateError);
    await server.asked.future;
    final clock = Stopwatch()..start();
    running.cancel!.cancel();
    await pending;

    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expectNothingLeft();
  });

  test('unpacking stops and leaves nothing', () async {
    final running = job(await serve(zip(3000)));

    final pending = expectLater(install(running), throwsStateError);
    var unpacking = false;
    for (var i = 0; i < 10000 && !unpacking; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      unpacking = temp
          .listSync(recursive: true)
          .any((e) => e.path.endsWith('.txt'));
    }
    expect(unpacking, isTrue);
    expect(running.cancel!.isSealed, isFalse);
    running.cancel!.cancel();
    await pending;

    expectNothingLeft();
  });

  test('one cancelled while another install unpacks never starts', () async {
    final installer = MarketplaceInstaller(config: config);
    final first = job(await serve(zip(3000)));
    final second = MarketplaceJob(
      mod: const GameBananaMod(
        id: 8,
        name: 'Other',
        author: '',
        profileUrl: '',
        hasFiles: true,
      ),
      file: GameBananaFile(
        name: 'other.zip',
        size: 1,
        downloadUrl: first.file.downloadUrl,
      ),
      gameKey: 'deadlock',
      cancel: MarketplaceCancel(),
    );

    await IOOverrides.runZoned(() async {
      final running = installer.install(first, (_) {});
      final waiting = expectLater(
        installer.install(second, (_) {}),
        throwsStateError,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      second.cancel!.cancel();
      expect(await running, 'Mina Coat');
      await waiting;
    }, getSystemTempDirectory: () => temp);

    expect(manager.listMods().map((mod) => mod.name), ['Mina Coat']);
    expect(temp.listSync(), isEmpty);
  });

  test('an install nobody cancels ends up in the library, sealed', () async {
    final running = job(await serve(zip(3)));

    expect(await install(running), 'Mina Coat');

    expect(running.cancel!.isSealed, isTrue);
    expect(
      File(p.join(library, 'Mina Coat', 'skin_dir.vpk')).readAsStringSync(),
      'new',
    );
    expect(config.marketplaceInstalls('deadlock'), {'7': 'Mina Coat'});
    expect(temp.listSync(), isEmpty);
  });

  test('a cancelled update keeps the mod it was about to replace', () async {
    File(p.join(library, 'Mina Coat', 'skin_dir.vpk'))
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    final server = await serve(zip(200), stall: true);
    final running = job(server, replaces: 'Mina Coat');

    final pending = expectLater(install(running), throwsStateError);
    await server.asked.future;
    running.cancel!.cancel();
    await pending;

    expect(manager.listMods().map((mod) => mod.name), ['Mina Coat']);
    expect(
      File(p.join(library, 'Mina Coat', 'skin_dir.vpk')).readAsStringSync(),
      'old',
    );
  });

  test('a cancel after the seal is refused', () {
    final cancel = MarketplaceCancel()..seal();

    cancel.cancel();

    expect(cancel.isCancelled, isFalse);
    expect(() => (MarketplaceCancel()..cancel()).seal(), throwsStateError);
  });
}
