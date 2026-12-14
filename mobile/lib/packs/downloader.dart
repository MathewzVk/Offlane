import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
  @override
  String toString() => 'DownloadCancelled';
}

class ChecksumMismatch implements Exception {
  const ChecksumMismatch(this.file);
  final String file;
  @override
  String toString() => 'ChecksumMismatch($file)';
}

class NetworkFailure implements Exception {
  const NetworkFailure(this.cause);
  final Object cause;
  @override
  String toString() => 'NetworkFailure($cause)';
}

Future<String> sha256OfFile(File f) async => (await sha256.bind(f.openRead()).first).toString();

Future<bool> fileMatches(File f, int bytes, String sha) async =>
    await f.exists() && await f.length() == bytes && await sha256OfFile(f) == sha;

/// Downloads one file with HTTP Range resume. Bytes land in `<dest>.part` and are only renamed to `dest`
/// after the SHA-256 matches, so a killed app or lost connection continues from the last byte written.
class Downloader {
  Downloader({HttpClient? client, this.maxRetries = 3, this.retryDelay = const Duration(milliseconds: 400), this.timeout = const Duration(seconds: 30)})
      : _client = client ?? (HttpClient()..autoUncompress = false..idleTimeout = Duration.zero);

  final HttpClient _client;
  final int maxRetries;
  final Duration retryDelay;
  final Duration timeout;

  void close() => _client.close(force: true);

  Future<void> download({
    required Uri url,
    required File dest,
    required int expectedBytes,
    required String sha256,
    CancelToken? cancel,
    void Function(int bytesSoFar)? onProgress,
  }) async {
    if (await fileMatches(dest, expectedBytes, sha256)) {
      onProgress?.call(expectedBytes);
      return;
    }
    final part = File('${dest.path}.part');
    await dest.parent.create(recursive: true);
    var failures = 0;
    var hashFailures = 0;
    while (true) {
      if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
      var offset = await part.exists() ? await part.length() : 0;
      if (offset > expectedBytes) {
        await part.delete();
        offset = 0;
      }
      onProgress?.call(offset);
      final before = offset;
      try {
        if (offset < expectedBytes) offset = await _fetch(url, part, offset, expectedBytes, cancel, onProgress);
        if (offset != expectedBytes) throw const HttpException('incomplete response');
        if (await sha256OfFile(part) == sha256) {
          if (await dest.exists()) await dest.delete();
          await part.rename(dest.path);
          return;
        }
        await part.delete();
        if (++hashFailures >= maxRetries) throw ChecksumMismatch(dest.uri.pathSegments.last);
      } on DownloadCancelled {
        rethrow;
      } on ChecksumMismatch {
        rethrow;
      } catch (e) {
        if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
        final now = await part.exists() ? await part.length() : 0;
        if (now > before) failures = 0;
        if (++failures > maxRetries) throw NetworkFailure(e);
        await Future<void>.delayed(retryDelay * failures);
      }
    }
  }

  Future<int> _fetch(Uri url, File part, int offset, int expected, CancelToken? cancel, void Function(int)? onProgress) async {
    final req = await _client.getUrl(url).timeout(timeout);
    if (offset > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
    final res = await req.close().timeout(timeout);
    final code = res.statusCode;
    if (code != 200 && code != 206) {
      await res.drain<void>();
      if (code == 416 && await part.exists()) await part.delete();
      throw HttpException('HTTP $code');
    }
    if (code == 206) {
      final cr = res.headers.value(HttpHeaders.contentRangeHeader) ?? '';
      if (!cr.startsWith('bytes $offset-')) {
        await res.drain<void>();
        throw HttpException('unexpected Content-Range "$cr"');
      }
    } else {
      offset = 0;
    }
    final sink = part.openWrite(mode: code == 206 ? FileMode.append : FileMode.write);
    try {
      await for (final chunk in res.timeout(timeout)) {
        if (cancel?.isCancelled ?? false) throw const DownloadCancelled();
        if (offset + chunk.length > expected) throw const HttpException('server sent more bytes than the manifest allows');
        sink.add(chunk);
        offset += chunk.length;
        onProgress?.call(offset);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }
    return offset;
  }
}
