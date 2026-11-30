import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mysic/features/updates/domain/update_logic.dart';

const _hexA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _hexB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

String _url(String tag, String name) =>
    'https://github.com/jesustheprograme/Mysic/releases/download/$tag/$name';

/// Una publicación como la devuelve GitHub, con lo justo.
Map<String, Object?> _release(
  String tag, {
  String? name,
  bool draft = false,
  bool prerelease = false,
  bool apk = true,
  String? digest,
  bool checksum = false,
  String? apkName,
  String body = 'Notas',
}) {
  final code = tag.replaceFirst('android-v', '');
  final file = apkName ?? 'Mysic-android-$code.apk';
  return {
    'tag_name': tag,
    'name': name ?? 'Mysic Android 0.11.3',
    'draft': draft,
    'prerelease': prerelease,
    'body': body,
    'assets': [
      if (apk)
        {
          'name': file,
          'state': 'uploaded',
          'size': 1234,
          'browser_download_url': _url(tag, file),
          'digest': digest,
        },
      if (checksum)
        {
          'name': '$file.sha256',
          'state': 'uploaded',
          'size': 90,
          'browser_download_url': _url(tag, '$file.sha256'),
          'digest': 'sha256:$_hexB',
        },
    ],
  };
}

Future<List<int>> _noFetch(String url) =>
    fail('No debía descargarse nada: $url');

void main() {
  group('etiquetas', () {
    test('solo vale android-v<N>', () {
      expect(versionCodeOfTag('android-v4160'), 4160);
      expect(versionCodeOfTag('v0.11.3'), isNull);
      expect(versionCodeOfTag('android-v'), isNull);
      expect(versionCodeOfTag('android-v41a'), isNull);
      expect(versionCodeOfTag('android-v-5'), isNull);
      expect(versionCodeOfTag('android-v0'), isNull);
      expect(versionCodeOfTag('android-v04160'), isNull);
      expect(versionCodeOfTag('Android-V4160'), isNull);
      expect(versionCodeOfTag('android-v4160-beta'), isNull);
      expect(versionCodeOfTag(null), isNull);
      expect(versionCodeOfTag(4160), isNull);
    });

    test('una etiqueta inválida no se ofrece', () {
      final found = newerCandidates([
        _release('v0.12.0', digest: 'sha256:$_hexA'),
        _release('android-vnext', digest: 'sha256:$_hexA'),
      ], installedCode: 4029);
      expect(found, isEmpty);
    });
  });

  group('huellas', () {
    test('digest de GitHub', () {
      expect(sha256FromDigest('sha256:$_hexA'), _hexA);
      expect(sha256FromDigest('SHA256:${_hexA.toUpperCase()}'), _hexA);
      expect(sha256FromDigest(_hexA), isNull);
      expect(sha256FromDigest('sha512:$_hexA'), isNull);
      expect(sha256FromDigest('sha256:abc'), isNull);
      expect(sha256FromDigest(null), isNull);
    });

    test('archivo .sha256', () {
      const apk = 'Mysic-android-4160.apk';
      expect(sha256FromChecksumFile('$_hexA  $apk\n', apk), _hexA);
      expect(sha256FromChecksumFile('$_hexA *$apk\r\n', apk), _hexA);
      expect(sha256FromChecksumFile('﻿${_hexA.toUpperCase()}', apk), _hexA);
      expect(sha256FromChecksumFile('$_hexA  dist/$apk', apk), _hexA);
      // La huella de otro archivo no sirve para este.
      expect(sha256FromChecksumFile('$_hexA  otro.apk', apk), isNull);
      expect(
        sha256FromChecksumFile('$_hexB  otro.apk\n$_hexA  $apk', apk),
        _hexA,
      );
      expect(sha256FromChecksumFile('no es una huella', apk), isNull);
      expect(sha256FromChecksumFile('', apk), isNull);
    });

    test('archivo .sha256 en UTF-16 (PowerShell)', () {
      const text = '$_hexA  Mysic-android-4160.apk\r\n';
      final utf16 = <int>[
        0xFF,
        0xFE,
        for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
      ];
      expect(decodeChecksumBytes(utf16), text);
      expect(decodeChecksumBytes(utf8.encode(text)), text);
    });

    test('comparar huellas', () {
      expect(sameSha256(_hexA, _hexA.toUpperCase()), isTrue);
      expect(sameSha256(_hexA, _hexB), isFalse);
      expect(sameSha256(null, null), isFalse);
      expect(sameSha256('abc', 'abc'), isFalse);
    });
  });

  group('qué publicación se ofrece', () {
    test('la huella llega en digest', () async {
      final found = newerCandidates([
        _release('android-v4160', digest: 'sha256:$_hexA'),
      ], installedCode: 4029);
      expect(found, hasLength(1));
      expect(found.single.sha256, _hexA);
      expect(found.single.sha256Url, isNull);

      final update = await pickUpdate(found, _noFetch);
      expect(update!.versionCode, 4160);
      expect(update.label, '0.11.3');
      expect(update.notes, 'Notas');
      expect(update.apkName, 'Mysic-android-4160.apk');
      expect(update.apkUrl, _url('android-v4160', 'Mysic-android-4160.apk'));
      expect(update.sha256, _hexA);
      expect(update.apkBytes, 1234);
    });

    test('sin digest, la huella sale del .sha256', () async {
      final found = newerCandidates([
        _release('android-v4160', checksum: true),
      ], installedCode: 4029);
      expect(found.single.sha256, isNull);
      final asked = <String>[];
      final update = await pickUpdate(found, (url) async {
        asked.add(url);
        return utf8.encode('$_hexA  Mysic-android-4160.apk\n');
      });
      expect(asked, [
        _url('android-v4160', 'Mysic-android-4160.apk.sha256'),
      ]);
      // La del contenido del archivo, no el digest del propio .sha256.
      expect(update!.sha256, _hexA);
    });

    test('con digest no se descarga el .sha256', () async {
      final found = newerCandidates([
        _release('android-v4160', digest: 'sha256:$_hexA', checksum: true),
      ], installedCode: 4029);
      expect((await pickUpdate(found, _noFetch))!.sha256, _hexA);
    });

    test('sin ninguna huella no se ofrece', () async {
      final found = newerCandidates([
        _release('android-v4160'),
        _release('android-v4161', digest: 'md5:abc'),
      ], installedCode: 4029);
      expect(found, isEmpty);
      expect(await pickUpdate(found, _noFetch), isNull);
    });

    test('un .sha256 ilegible deja pasar a la siguiente más nueva', () async {
      final found = newerCandidates([
        _release('android-v4170', checksum: true),
        _release('android-v4160', digest: 'sha256:$_hexB'),
      ], installedCode: 4029);
      final update = await pickUpdate(found, (_) async => utf8.encode('roto'));
      expect(update!.versionCode, 4160);
    });

    test('un fallo de red al leer el .sha256 se propaga', () {
      final found = newerCandidates([
        _release('android-v4170', checksum: true),
      ], installedCode: 4029);
      expect(
        pickUpdate(found, (_) async => throw StateError('sin red')),
        throwsStateError,
      );
    });

    test('borradores y prereleases no cuentan', () {
      final found = newerCandidates([
        _release('android-v4180', digest: 'sha256:$_hexA', draft: true),
        _release('android-v4170', digest: 'sha256:$_hexA', prerelease: true),
      ], installedCode: 4029);
      expect(found, isEmpty);
    });

    test('sin APK (o con otro nombre) no se ofrece', () {
      final found = newerCandidates([
        _release('android-v4160', apk: false, checksum: true),
        _release(
          'android-v4161',
          apkName: 'app-release.apk',
          digest: 'sha256:$_hexA',
        ),
        {'tag_name': 'android-v4162', 'draft': false, 'prerelease': false},
      ], installedCode: 4029);
      expect(found, isEmpty);
    });

    test('un APK a medio subir o fuera de GitHub no se ofrece', () {
      final uploading = _release('android-v4160', digest: 'sha256:$_hexA');
      ((uploading['assets']! as List).first as Map)['state'] = 'starter';
      final elsewhere = _release('android-v4161', digest: 'sha256:$_hexA');
      ((elsewhere['assets']! as List).first as Map)['browser_download_url'] =
          'http://example.com/Mysic-android-4161.apk';
      expect(
        newerCandidates([uploading, elsewhere], installedCode: 4029),
        isEmpty,
      );
    });

    test('igual o menor que la instalada nunca se ofrece', () {
      final releases = [
        _release('android-v4160', digest: 'sha256:$_hexA'),
        _release('android-v4100', digest: 'sha256:$_hexA'),
      ];
      expect(newerCandidates(releases, installedCode: 4160), isEmpty);
      expect(newerCandidates(releases, installedCode: 5000), isEmpty);
      expect(
        newerCandidates(releases, installedCode: 4159).single.versionCode,
        4160,
      );
    });

    test('entre varias publicaciones gana la de código mayor', () async {
      final found = newerCandidates([
        // Las de escritorio comparten repositorio.
        {
          'tag_name': 'v0.12.0',
          'draft': false,
          'prerelease': false,
          'assets': [
            {
              'name': 'Mysic_0.12.0_x64-setup.exe',
              'browser_download_url': _url('v0.12.0', 'setup.exe'),
              'digest': 'sha256:$_hexB',
            },
          ],
        },
        _release('android-v4100', digest: 'sha256:$_hexB'),
        _release(
          'android-v4200',
          name: 'Mysic Android 0.12.0',
          digest: 'sha256:$_hexA',
        ),
        _release('android-v4160', digest: 'sha256:$_hexB'),
        _release('android-v4000', digest: 'sha256:$_hexB'),
        _release('android-v4300', digest: 'sha256:$_hexB', prerelease: true),
        'basura',
      ], installedCode: 4029);
      expect(found.map((c) => c.versionCode), [4200, 4160, 4100]);
      final update = await pickUpdate(found, _noFetch);
      expect(update!.versionCode, 4200);
      expect(update.label, '0.12.0');
      expect(update.sha256, _hexA);
    });

    test('una respuesta que no es una lista es un error', () {
      expect(
        () => newerCandidates({'message': 'rate limit'}, installedCode: 1),
        throwsFormatException,
      );
    });
  });

  test('nombre visible de la versión', () {
    expect(versionLabel('Mysic Android 0.11.3', 4160), '0.11.3');
    expect(versionLabel('Mysic Android 0.11.3-rc.2', 4160), '0.11.3-rc.2');
    expect(versionLabel('Versión nueva', 4160), '4160');
    expect(versionLabel(null, 4160), '4160');
  });

  test('cuándo toca la comprobación silenciosa', () {
    const hour = 3600 * 1000;
    const now = 100 * hour;
    expect(shouldCheckForUpdate(lastCheckMs: null, nowMs: now), isTrue);
    expect(shouldCheckForUpdate(lastCheckMs: now, nowMs: now), isFalse);
    expect(
      shouldCheckForUpdate(lastCheckMs: now - 6 * hour + 1, nowMs: now),
      isFalse,
    );
    expect(
      shouldCheckForUpdate(lastCheckMs: now - 6 * hour, nowMs: now),
      isTrue,
    );
    // El reloj del teléfono retrocedió: no se espera a que lo alcance.
    expect(shouldCheckForUpdate(lastCheckMs: now + hour, nowMs: now), isTrue);
    expect(
      shouldCheckForUpdate(
        lastCheckMs: now - hour,
        nowMs: now,
        interval: const Duration(minutes: 30),
      ),
      isTrue,
    );
  });
}
