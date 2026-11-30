// Lógica pura del actualizador: leer las publicaciones de GitHub, decidir cuál
// se ofrece y comprobar huellas. Sin Flutter ni red, para poder probarla.
import 'dart:convert';

/// Repositorio público donde se publican las versiones.
const updateRepository = 'jesustheprograme/Mysic';

/// Consulta de las últimas publicaciones (las de Android y las de escritorio).
const updateReleasesUrl =
    'https://api.github.com/repos/$updateRepository/releases?per_page=30';

/// La comprobación silenciosa se repite como mucho con esta frecuencia.
const updateCheckInterval = Duration(hours: 6);

/// Nombre del APK universal de una versión.
String apkNameFor(int versionCode) => 'Mysic-android-$versionCode.apk';

final _tagPattern = RegExp(r'^android-v([1-9][0-9]{0,8})$');
final _hexPattern = RegExp(r'^[0-9a-f]{64}$');
final _versionPattern = RegExp(r'\d+\.\d+\.\d+[0-9A-Za-z.+\-]*');

/// El `versionCode` de una etiqueta `android-v<N>`, o null si no lo es.
int? versionCodeOfTag(Object? tag) {
  if (tag is! String) return null;
  final match = _tagPattern.firstMatch(tag.trim());
  return match == null ? null : int.parse(match.group(1)!);
}

/// 64 dígitos hexadecimales en minúscula, o null si [raw] no es un SHA-256.
String? normalizeSha256(String? raw) {
  if (raw == null) return null;
  final hex = raw.trim().toLowerCase();
  return _hexPattern.hasMatch(hex) ? hex : null;
}

/// La huella del campo `digest` de un adjunto (`sha256:<hex>`).
String? sha256FromDigest(Object? digest) {
  if (digest is! String) return null;
  final value = digest.trim();
  if (!value.toLowerCase().startsWith('sha256:')) return null;
  return normalizeSha256(value.substring(7));
}

/// La huella de [apkName] en un archivo `.sha256` (`<hex>  <nombre>` por
/// línea, como `sha256sum`). Una línea con solo la huella también vale; una
/// que nombre otro archivo, no.
String? sha256FromChecksumFile(String text, String apkName) {
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.replaceAll('﻿', '').trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'\s+'));
    final hex = normalizeSha256(parts.first);
    if (hex == null) continue;
    if (parts.length == 1) return hex;
    var name = parts.sublist(1).join(' ');
    if (name.startsWith('*')) name = name.substring(1);
    if (name.split(RegExp(r'[\\/]')).last == apkName) return hex;
  }
  return null;
}

/// Texto de un `.sha256` descargado. PowerShell los escribe a veces en UTF-16
/// o con marca de orden de bytes; ambos casos se leen bien.
String decodeChecksumBytes(List<int> bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    final units = <int>[
      for (var i = 2; i + 1 < bytes.length; i += 2)
        bytes[i] | (bytes[i + 1] << 8),
    ];
    return String.fromCharCodes(units);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// Si dos huellas son la misma (sin distinguir mayúsculas).
bool sameSha256(String? a, String? b) {
  final left = normalizeSha256(a);
  return left != null && left == normalizeSha256(b);
}

/// Si toca la comprobación silenciosa: nunca se hizo, pasó el intervalo o el
/// reloj del teléfono retrocedió.
bool shouldCheckForUpdate({
  required int? lastCheckMs,
  required int nowMs,
  Duration interval = updateCheckInterval,
}) {
  if (lastCheckMs == null || lastCheckMs > nowMs) return true;
  return nowMs - lastCheckMs >= interval.inMilliseconds;
}

/// Cómo se nombra una versión al usuario: el número del título de la
/// publicación («Mysic Android 0.11.3» → «0.11.3») o, si no trae, su código.
String versionLabel(Object? releaseName, int versionCode) {
  if (releaseName is String) {
    final match = _versionPattern.firstMatch(releaseName);
    if (match != null) return match.group(0)!;
  }
  return '$versionCode';
}

/// Solo se descarga de GitHub y por HTTPS.
bool _trustedUrl(Object? url) {
  if (url is! String) return false;
  final uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'https' && uri.host == 'github.com';
}

/// Una publicación más nueva que la instalada y con APK. Su huella viene ya en
/// [sha256] (campo `digest`) o hay que leerla de [sha256Url].
class UpdateCandidate {
  const UpdateCandidate({
    required this.versionCode,
    required this.label,
    required this.notes,
    required this.apkName,
    required this.apkUrl,
    this.apkBytes,
    this.sha256,
    this.sha256Url,
  }) : assert(sha256 != null || sha256Url != null);

  final int versionCode;
  final String label;
  final String notes;
  final String apkName;
  final String apkUrl;
  final int? apkBytes;
  final String? sha256;
  final String? sha256Url;
}

/// La actualización que se ofrece: APK y huella con la que se comprueba.
class AppUpdate {
  const AppUpdate({
    required this.versionCode,
    required this.label,
    required this.notes,
    required this.apkName,
    required this.apkUrl,
    required this.sha256,
    this.apkBytes,
  });

  final int versionCode;
  final String label;
  final String notes;
  final String apkName;
  final String apkUrl;
  final String sha256;
  final int? apkBytes;
}

/// Las publicaciones que podrían instalarse sobre [installedCode], de la más
/// nueva a la más antigua. Se descartan borradores, prereleases, etiquetas que
/// no sean `android-v<N>`, las de código igual o menor (Android no deja bajar
/// de versión), las que no traen su APK y las que no tienen ninguna huella.
List<UpdateCandidate> newerCandidates(
  Object? releases, {
  required int installedCode,
}) {
  if (releases is! List) {
    throw const FormatException('La lista de publicaciones no es válida');
  }
  final byCode = <int, UpdateCandidate>{};
  for (final release in releases) {
    if (release is! Map) continue;
    if (release['draft'] == true || release['prerelease'] == true) continue;
    final code = versionCodeOfTag(release['tag_name']);
    if (code == null || code <= installedCode || byCode.containsKey(code)) {
      continue;
    }
    final assets = release['assets'];
    if (assets is! List) continue;
    final apkName = apkNameFor(code);
    Map? apk;
    Map? checksum;
    for (final asset in assets) {
      if (asset is! Map || !_trustedUrl(asset['browser_download_url'])) {
        continue;
      }
      // Un adjunto a medio subir todavía no se puede descargar.
      final state = asset['state'];
      if (state is String && state != 'uploaded') continue;
      if (asset['name'] == apkName) apk ??= asset;
      if (asset['name'] == '$apkName.sha256') checksum ??= asset;
    }
    if (apk == null) continue;
    final sha256 = sha256FromDigest(apk['digest']);
    if (sha256 == null && checksum == null) continue;
    final body = release['body'];
    final size = apk['size'];
    byCode[code] = UpdateCandidate(
      versionCode: code,
      label: versionLabel(release['name'], code),
      notes: body is String ? body.trim() : '',
      apkName: apkName,
      apkUrl: apk['browser_download_url'] as String,
      apkBytes: size is int && size > 0 ? size : null,
      sha256: sha256,
      sha256Url: sha256 == null
          ? checksum!['browser_download_url'] as String
          : null,
    );
  }
  return byCode.values.toList()
    ..sort((a, b) => b.versionCode.compareTo(a.versionCode));
}

/// La actualización que se ofrece: la de código mayor con huella válida. Si
/// la huella no vino en `digest`, [fetchChecksum] descarga el `.sha256`; una
/// publicación cuyo archivo no trae una huella legible se salta. Los fallos de
/// red de [fetchChecksum] se propagan: no se sabe si hay actualización.
Future<AppUpdate?> pickUpdate(
  List<UpdateCandidate> candidates,
  Future<List<int>> Function(String url) fetchChecksum,
) async {
  for (final candidate in candidates) {
    var sha256 = candidate.sha256;
    if (sha256 == null) {
      final bytes = await fetchChecksum(candidate.sha256Url!);
      sha256 = sha256FromChecksumFile(
        decodeChecksumBytes(bytes),
        candidate.apkName,
      );
    }
    if (sha256 == null) continue;
    return AppUpdate(
      versionCode: candidate.versionCode,
      label: candidate.label,
      notes: candidate.notes,
      apkName: candidate.apkName,
      apkUrl: candidate.apkUrl,
      sha256: sha256,
      apkBytes: candidate.apkBytes,
    );
  }
  return null;
}
