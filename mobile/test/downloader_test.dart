import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/packs/downloader.dart';
import 'package:path/path.dart' as p;

import 'support/test_server.dart';

void main() {
  late TestServer server;
  late Directory dir;
  final data = bytesOf(20000);
  late String digest;

  setUp(() async {
    server = await TestServer({'core.pmtiles': data}).start();
    dir = await Directory.systemTemp.createTemp('dl');
    digest = sha(data);
  });

  tearDown(() async {
    await server.stop();
    await dir.delete(recursive: true);
  });

  Downloader dl({int retries = 3}) => Downloader(maxRetries: retries, retryDelay: const Duration(milliseconds: 5));
  Uri url() => server.base.resolve('packs/h/core.pmtiles');
  File dest() => File(p.join(dir.path, 'core.pmtiles'));

  test('downloads, verifies, and leaves no .part file', () async {
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(await dest().readAsBytes(), data);
    expect(await File('${dest().path}.part').exists(), isFalse);
  });

  test('resumes from an existing .part with a Range request', () async {
    await File('${dest().path}.part').writeAsBytes(data.sublist(0, 7000));
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(await dest().readAsBytes(), data);
    expect(server.requests.single.range, 'bytes=7000-');
  });

  test('a dropped connection resumes from the last byte, not from zero', () async {
    server.dropAfterBytes = 9000;
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(await dest().readAsBytes(), data);
    expect(server.requests.length, 2);
    expect(server.requests[1].range, startsWith('bytes='));
    expect(server.requests[1].range, isNot('bytes=0-'));
  });

  test('a corrupt file is re-fetched automatically', () async {
    server.corruptResponses = 1;
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(await dest().readAsBytes(), data);
    expect(server.requests.length, 2);
  });

  test('persistent corruption ends in ChecksumMismatch', () async {
    server.corruptResponses = 99;
    await expectLater(
      dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest),
      throwsA(isA<ChecksumMismatch>()),
    );
    expect(await dest().exists(), isFalse);
  });

  test('a server that ignores Range restarts cleanly from zero', () async {
    server.ignoreRange = true;
    await File('${dest().path}.part').writeAsBytes(data.sublist(0, 5000));
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(await dest().readAsBytes(), data);
  });

  test('cancel keeps the .part, and a later call resumes it', () async {
    server.chunkDelay = const Duration(milliseconds: 15);
    server.chunkSize = 1000;
    final cancel = CancelToken();
    final f = dl().download(
      url: url(),
      dest: dest(),
      expectedBytes: data.length,
      sha256: digest,
      cancel: cancel,
      onProgress: (b) {
        if (b >= 3000) cancel.cancel();
      },
    );
    await expectLater(f, throwsA(isA<DownloadCancelled>()));
    final partial = await File('${dest().path}.part').length();
    expect(partial, greaterThanOrEqualTo(3000));
    expect(partial, lessThan(data.length));

    server.chunkDelay = Duration.zero;
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(await dest().readAsBytes(), data);
    expect(server.requests.last.range, 'bytes=$partial-');
  });

  test('gives up with NetworkFailure after repeated failures', () async {
    final target = url();
    await server.stop();
    await expectLater(
      dl(retries: 2).download(url: target, dest: dest(), expectedBytes: data.length, sha256: digest),
      throwsA(isA<NetworkFailure>()),
    );
    server = await TestServer({}).start();
  });

  test('an already-complete verified file is not downloaded again', () async {
    await dest().writeAsBytes(data);
    await dl().download(url: url(), dest: dest(), expectedBytes: data.length, sha256: digest);
    expect(server.requests, isEmpty);
  });
}
