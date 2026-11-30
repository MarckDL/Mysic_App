import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/offline_mode.dart';
import '../domain/update_logic.dart';

/// La versión de Mysic instalada en el teléfono.
class InstalledVersion {
  const InstalledVersion({required this.name, required this.code});

  /// Nombre visible, p. ej. `0.11.2-rc.12`.
  final String name;

  /// `versionCode` de Android, el que decide si otra versión es más nueva.
  final int code;
}

/// Qué dijo el instalador del sistema.
enum InstallOutcome { success, cancelled }

/// Un fallo del actualizador con un motivo que se puede enseñar tal cual.
class UpdateFailure implements Exception {
  const UpdateFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Todo lo que el actualizador hace fuera de la app: GitHub, disco e
/// instalador. Las pruebas lo sustituyen por uno de mentira.
abstract class UpdateBackend {
  /// La versión instalada, o null si no se puede leer.
  Future<InstalledVersion?> installed();

  /// El JSON ya decodificado de las publicaciones del repositorio.
  Future<Object?> fetchReleases();

  /// El contenido de un archivo pequeño (el `.sha256`).
  Future<List<int>> fetchBytes(String url);

  /// Descarga el APK a la caché de la app, borrando descargas anteriores, y
  /// devuelve su ruta. [onProgress] recibe bytes recibidos y totales (-1 si el
  /// servidor no dice el tamaño).
  Future<String> download(
    AppUpdate update,
    void Function(int received, int total) onProgress,
  );

  /// SHA-256 en hexadecimal del archivo de [path].
  Future<String> sha256Of(String path);

  /// Borra las descargas del actualizador.
  Future<void> discardDownloads();

  /// Entrega el APK al instalador del sistema y espera su respuesta. Lanza
  /// [UpdateFailure] con el motivo si el sistema rechaza la instalación.
  Future<InstallOutcome> install(String path);

  /// Cuándo fue la última comprobación correcta (milisegundos desde 1970).
  Future<int?> lastCheckMs();

  Future<void> saveLastCheck(int ms);
}

/// El de verdad: GitHub con Dio, la caché de la app y el canal nativo
/// `com.mysic/updater` (sesión de `PackageInstaller`).
class RealUpdateBackend implements UpdateBackend {
  RealUpdateBackend({Dio? dio})
    : _dio =
          dio ??
          (Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
              headers: const {'User-Agent': 'Mysic-Android'},
            ),
          )..interceptors.add(OfflineMode.dioGuard));

  static const _channel = MethodChannel('com.mysic/updater');
  static const _lastCheckFile = 'update_last_check.txt';

  final Dio _dio;

  @override
  Future<InstalledVersion?> installed() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final code = int.tryParse(info.buildNumber);
      if (code == null) return null;
      return InstalledVersion(name: info.version, code: code);
    } on Object {
      return null;
    }
  }

  @override
  Future<Object?> fetchReleases() async {
    final response = await _dio.get<Object?>(
      updateReleasesUrl,
      options: Options(
        headers: const {'Accept': 'application/vnd.github+json'},
        responseType: ResponseType.json,
      ),
    );
    return response.data;
  }

  @override
  Future<List<int>> fetchBytes(String url) async {
    final response = await _dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    return response.data ?? const [];
  }

  Future<Directory> _downloadDir() async {
    final cache = await getTemporaryDirectory();
    return Directory('${cache.path}${Platform.pathSeparator}update');
  }

  @override
  Future<void> discardDownloads() async {
    try {
      final dir = await _downloadDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } on Object {
      // Si no se puede borrar, la siguiente descarga lo vuelve a intentar.
    }
  }

  @override
  Future<String> download(
    AppUpdate update,
    void Function(int received, int total) onProgress,
  ) async {
    // Un solo APK cada vez: lo que dejara un intento anterior se borra antes.
    await discardDownloads();
    final dir = await _downloadDir();
    await dir.create(recursive: true);
    final path = '${dir.path}${Platform.pathSeparator}${update.apkName}';
    await _dio.download(
      update.apkUrl,
      path,
      onReceiveProgress: onProgress,
      options: Options(headers: const {'Accept': 'application/octet-stream'}),
    );
    return path;
  }

  @override
  Future<String> sha256Of(String path) async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  }

  @override
  Future<InstallOutcome> install(String path) async {
    try {
      final result = await _channel.invokeMethod<String>('install', {
        'path': path,
      });
      return result == 'cancelled'
          ? InstallOutcome.cancelled
          : InstallOutcome.success;
    } on PlatformException catch (error) {
      throw UpdateFailure(
        error.message ?? 'El sistema rechazó la instalación (${error.code}).',
      );
    } on MissingPluginException {
      throw const UpdateFailure('Este dispositivo no puede instalar el APK.');
    }
  }

  Future<File> _lastCheck() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}$_lastCheckFile');
  }

  @override
  Future<int?> lastCheckMs() async {
    try {
      final file = await _lastCheck();
      if (!await file.exists()) return null;
      return int.tryParse((await file.readAsString()).trim());
    } on Object {
      return null;
    }
  }

  @override
  Future<void> saveLastCheck(int ms) async {
    try {
      await (await _lastCheck()).writeAsString('$ms');
    } on Object {
      // Sin poder guardarla, la próxima apertura vuelve a comprobar.
    }
  }
}

/// El motivo de un fallo, en palabras para el usuario.
String describeUpdateError(Object error) {
  if (error is UpdateFailure) return error.message;
  if (error is OfflineFailure) {
    return 'Desactiva «Solo canciones descargadas» para usar internet.';
  }
  if (error is DioException) {
    if (error.error is OfflineFailure) {
      return describeUpdateError(error.error!);
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'GitHub tardó demasiado en responder.';
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        if (status == 403 || status == 429) {
          return 'GitHub ha limitado las consultas. Inténtalo más tarde.';
        }
        return 'GitHub respondió con el error $status.';
      case DioExceptionType.cancel:
        return 'Se canceló la operación.';
      case _:
        return 'No hay conexión con GitHub. Revisa tu internet.';
    }
  }
  if (error is FormatException) return 'GitHub devolvió una respuesta rara.';
  if (error is FileSystemException) {
    return 'No se pudo guardar la descarga en el teléfono.';
  }
  return 'Algo salió mal. Inténtalo de nuevo.';
}
