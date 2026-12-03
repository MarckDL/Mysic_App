# Mysic

[![Descargar Mysic App](https://img.shields.io/badge/Descargar_Mysic_App-Android_(APK)-2ea44f?style=for-the-badge&logo=android&logoColor=white)](https://github.com/jesustheprograme/Mysic/releases/download/android-v4176/Mysic-android-4176.apk)

> **Vigente (22 nov 2026): la app móvil ya no usa Firebase, Render ni PostgreSQL.** La identidad es la sesión de YouTube Music y todo va directo desde el teléfono. Lo que dice el resto de este README sobre Google Sign-In, Firebase, Express y PostgreSQL describe el diseño original. Arquitectura actual: [docs/21-arquitectura-movil-ytm.md](docs/21-arquitectura-movil-ytm.md).


**Aplicación móvil de exploración musical con biblioteca personalizada, autenticación Google y funcionalidades sociales.**

Mysic es un proyecto personal y académico desarrollado con Flutter, Node.js, Express y PostgreSQL.

Permite explorar un catálogo musical, gestionar playlists, guardar favoritos, calificar canciones, publicar comentarios y consultar estadísticas de escucha.

La autenticación se realiza mediante Google Sign-In y Firebase Authentication.

> Sprint 11 cerrado y verificado como `sprint-11-v0.11.0`. Incorpora navegación
> Inicio, Buscar y Biblioteca, Cuenta y apodos privados. El cierre registra
> 79 pruebas Flutter, 186 backend y aceptación con dos cuentas Google en Android.
> Ver [evidencia](docs/17-plan-sprint-11.md).
>
> Android 4028 conecta bibliotecas en vivo. La cuenta de escritorio y el canal de Google se pueden seleccionar desde Cuenta. [Fuentes musicales](docs/youtube-music-mode.md)
>
> La matriz específica con red móvil del operador y las optimizaciones de latencia
> no anticipada continúan como trabajo del Sprint 13.
>
> El catálogo experimental utiliza `youtubei.js` desde el backend. La disponibilidad
> de metadatos no garantiza que un stream sea completo o reproducible. La resolución,
> atestación, caducidad y entrega por rangos se validan por separado.

## Características previstas

- Inicio de sesión con Google.
- Perfiles de usuario.
- Búsqueda musical.
- Reproductor de audio.
- Reproducción en segundo plano.
- Playlists personales persistidas, privadas o públicas.
- Favoritos.
- Calificaciones.
- Comentarios.
- Historial de escucha.
- Estadísticas personales.
- Sincronización de datos en PostgreSQL.

## Stack tecnológico

| Capa                       | Tecnología                     |
| -------------------------- | ------------------------------ |
| Mobile                     | Flutter / Dart                 |
| Backend                    | Node.js / Express / TypeScript |
| Autenticación              | Firebase Auth / Google Sign-In |
| Validación JWT             | Firebase Admin SDK             |
| Base de datos              | PostgreSQL / Supabase          |
| ORM                        | Prisma                         |
| Catálogo experimental      | youtubei.js                    |
| Resolución de audio Android | NewPipeExtractor               |
| Reproductor                | just_audio / audio_service     |
| Estado                     | Riverpod                       |
| Navegación                 | go_router                      |
| Gestor de paquetes backend | pnpm                           |
| Versionado                 | Git / GitHub                   |

## Arquitectura

```mermaid
flowchart LR
    Mobile["Flutter"] -->|"HTTPS + JWT"| API["Express API"]
    Mobile --> Auth["Firebase Auth"]
    API --> Admin["Firebase Admin SDK"]
    API --> DB[("PostgreSQL")]
    API --> Provider["MusicProvider"]
    Provider --> YT["youtubei.js"]
    Mobile --> DevicePlayback["Resolvedor Android"]
    DevicePlayback --> Player["Stream temporal por rangos"]
    API -. fallback .-> Player
```

El backend gestiona autenticación, autorización, catálogo y persistencia. Android
resuelve únicamente URLs efímeras de reproducción cuando la IP cloud es rechazada.

La aplicación móvil no accede directamente a PostgreSQL.

## Estructura del repositorio

```text
Mysic_App/
├── AGENTS.md
├── README.md
├── .gitignore
├── docs/
│   ├── 01-arquitectura.md
│   ├── 02-base-de-datos.md
│   ├── 03-requisitos.md
│   └── 04-sprints-roadmap.md
├── backend/
│   ├── src/
│   ├── prisma/
│   ├── tests/
│   ├── package.json
│   ├── pnpm-lock.yaml
│   └── .env.example
├── mobile/
│   ├── lib/
│   ├── test/
│   ├── android/
│   ├── ios/
│   └── pubspec.yaml
└── .github/
    └── workflows/
```

`backend/` y `mobile/` (Android) están implementados como base del Sprint 1. Health y el arranque Android fueron demostrados localmente. Consultar [seguimiento](docs/05-sprint-01-seguimiento.md) y [mobile/README.md](mobile/README.md). iOS queda para una ampliación.

## Requisitos previos

### Obligatorios

- Git.
- Cuenta de GitHub.
- Acceso SSH configurado.
- Node.js LTS compatible.
- pnpm.
- Flutter SDK.
- Android SDK.
- Java JDK compatible.
- Proyecto Firebase (se configura en Sprint 2).
- Proyecto Supabase PostgreSQL (se configura en Sprint 3).

### Recomendados

- VS Code.
- Android Studio.
- Docker.
- PostgreSQL Client.
- Dispositivo Android físico.

Verificar instalación:

```bash
git --version
node --version
pnpm --version
flutter doctor -v
java -version
```

## 1. Clonar el repositorio

Comprobar conexión SSH:

```bash
ssh -T git@github.com
```

Clonar:

```bash
git clone git@github.com:MarckDL/Mysic_App.git
cd Mysic_App
```

Verificar remoto:

```bash
git remote -v
```

Si el repositorio es privado, se necesitan permisos de acceso.

## 2. Configurar backend

Entrar en el directorio:

```bash
cd backend
```

Instalar dependencias:

```bash
pnpm install --frozen-lockfile
```

Crear archivo de entorno a partir de la plantilla:

```bash
cp .env.example .env
```

Variables actuales:

```dotenv
NODE_ENV=development
PORT=3000
FIREBASE_PROJECT_ID=your-project-id
GOOGLE_APPLICATION_CREDENTIALS=/absolute/path/outside-repository/service-account.json
```

Los valores anteriores son ejemplos, no credenciales reales. El JSON administrativo
se guarda fuera del repositorio. En infraestructura administrada se puede usar ADC
sin archivo de clave. `DATABASE_URL` y Prisma se añadirán en el Sprint 3.
Nunca subir `.env` ni credenciales administrativas a Git.

### Inicializar Prisma

Cuando se haya creado el esquema:

```bash
pnpm exec prisma generate
pnpm exec prisma migrate dev
```

Para migraciones ya existentes en un entorno desplegado:

```bash
pnpm exec prisma migrate deploy
```

### Ejecutar servidor

Ejecutar en desarrollo:

```bash
pnpm dev
```

Endpoint esperado:

```text
http://localhost:3000/api/v1/health
```

Ejemplo de respuesta:

```json
{
  "status": "ok"
}
```

## 3. Configurar Firebase

Consultar la guía paso a paso del [Sprint 2](docs/06-sprint-02-autenticacion.md).

1. Crear un proyecto Firebase y habilitar Authentication con Google.
2. Registrar Android con paquete `com.mysic.mysic` y las huellas SHA del equipo.
3. Descargar `google-services.json` de esa app después de habilitar Google.
4. Desde `mobile/`, convertirlo con `python3 tool/configure_firebase.py /ruta/google-services.json`.
5. Configurar el mismo proyecto y ADC en el backend.
6. Ejecutar `flutter run --dart-define-from-file=config/firebase.android.json`.

La configuración cliente se carga mediante `FirebaseOptions` y un `serverClientId`
OAuth web explícito. No se necesita aplicar Google Services en Gradle para esta
modalidad ni importar un archivo `firebase_options.dart`. CI compila sin datos de
un proyecto real; el login real requiere configuración y verificación independientes.
Los archivos de configuración locales están excluidos de Git.

## 4. Configurar Flutter

Desde la raíz:

```bash
cd mobile
```

Instalar dependencias:

```bash
flutter pub get
```

Comprobar entorno:

```bash
flutter doctor -v
```

Listar dispositivos:

```bash
flutter devices
```

Ejecutar aplicación:

```bash
flutter run
```

Para utilizar un dispositivo Android físico:

1. Activar opciones de desarrollador.
2. Activar depuración USB.
3. Conectar el dispositivo.
4. Confirmar autorización.
5. Ejecutar `flutter devices`.
6. Ejecutar `flutter run`.

### URL del backend

En Android Emulator, el host local suele ser accesible mediante:

```text
http://10.0.2.2:3000
```

En dispositivo físico, usar una dirección alcanzable desde el dispositivo, por ejemplo la IP local del equipo de desarrollo.

La configuración se definirá mediante `--dart-define` o un mecanismo equivalente.

Configuración prevista para la futura conexión HTTP:

```bash
flutter run \
  --dart-define=API_BASE_URL=http://10.0.2.2:3000
```

`ApiConfig` lee esta variable y el cliente de sesión solicita `/api/v1/auth/session`
con un Firebase ID token. Se requiere Firebase configurado y el backend activo.

El tráfico HTTP local requiere configuración de desarrollo apropiada. Los despliegues remotos deben utilizar HTTPS.

## 5. Pruebas

### Backend

```bash
cd backend
pnpm test
pnpm lint
```

### Flutter

```bash
cd mobile
flutter analyze
flutter test
```

Backend también dispone de `pnpm typecheck`, `pnpm format:check` y `pnpm build`. Las verificaciones requieren instalar primero las dependencias.

## 6. Generar APK

Desde `mobile/`:

```bash
flutter build apk --release
```

Ruta habitual de salida:

```text
build/app/outputs/flutter-apk/app-release.apk
```

La configuración de Firebase, la firma Android y la URL del backend deben verificarse antes de distribuir una compilación de prueba.

## 7. Roadmap

| Sprint | Objetivo                   |
| ------ | -------------------------- |
| 01     | Fundamentos                |
| 02     | Google Sign-In             |
| 03     | PostgreSQL y usuarios      |
| 04     | Catálogo                   |
| 05     | Viabilidad de reproducción |
| 06     | Reproductor                |
| 07     | Playlists                  |
| 08     | Favoritos y ratings        |
| 09     | Comentarios                |
| 10     | Historial                  |
| 11     | Interfaz y navegación     |
| 12     | Estadísticas               |
| 13     | Optimización               |
| 14     | Importación de YouTube Music |
| 15     | Pruebas                    |
| 16     | Entrega académica          |

El roadmap contempla 16 sprints de dos semanas. El Sprint 11 reúne Inicio,
Buscar y Biblioteca en una barra inferior, con acceso a Cuenta desde cada pestaña.

Consultar `docs/04-sprints-roadmap.md`.

## 8. Convención Git

Utilizar Conventional Commits:

```text
feat(auth): add Google Sign-In
feat(playlists): implement CRUD
fix(catalog): handle provider errors
docs: update architecture
```

Al finalizar y verificar cada Sprint, se debe realizar commit, push y etiqueta formal de versión.

Ejemplo:

```bash
git add .
git commit -m "chore(sprint-01): complete foundation"
git push origin main
git tag -a sprint-01-v0.1.0 -m "Sprint 01 verified"
git push origin sprint-01-v0.1.0
```

No ejecutar el cierre sin revisar cambios, pruebas y secretos.

## 9. Documentación

- [Arquitectura](docs/01-arquitectura.md)
- [Base de datos](docs/02-base-de-datos.md)
- [Requisitos](docs/03-requisitos.md)
- [Roadmap](docs/04-sprints-roadmap.md)
- [Plan de resolución de audio y letras](docs/11-plan-resolucion-audio-letras.md)
- [Instrucciones para agentes](AGENTS.md)

## 10. Limitaciones

- youtubei.js utiliza interfaces no oficiales.
- Los metadatos externos pueden cambiar.
- El acceso a streams puede estar restringido.
- El backend gratuito puede suspenderse por inactividad.
- Las cuotas de Firebase y Supabase están sujetas a sus condiciones vigentes.
- La reproducción depende de APIs internas, atestación y URLs temporales que pueden
  cambiar o ser rechazadas sin aviso.

## 11. Autor

MarckDL

Proyecto académico y de portafolio.

Licencia del proyecto: GPL-3.0-or-later. Consultar [LICENSE](LICENSE) y
[avisos de terceros](THIRD_PARTY_NOTICES.md).

## 12. Estado

En desarrollo.

La documentación describe el diseño objetivo; no implica que todos los módulos estén implementados.

### Audio nativo experimental — Sprint 6

Inicio → **Probar audio de YouTube** abre una fuente de prueba abierta (Big Buck
Bunny). Los detalles de búsqueda incluyen **Reproducir audio** para el mismo ID.
El backend resuelve AAC/M4A con PoToken en un worker aislado y lo entrega mediante
un proxy HTTP Range autenticado; requiere Node LTS compatible y conservar
`backend/tool/` al ejecutar el build. No garantiza disponibilidad de todas las pistas.
El reproductor se mantiene durante la sesión al navegar e incluye cola en memoria,
mini reproductor, seek y servicio multimedia Android. El transporte fue validado
en un dispositivo Android físico durante más de tres minutos, en segundo plano y
con pantalla bloqueada. No incluye persistencia de cola. Evidencia y límites en
[el cierre del Sprint 6](docs/10-sprint-06-plan.md).
El backend calienta el resolvedor al iniciar y la cola precarga únicamente la
resolución de la pista siguiente; salvo la validación final de 256 bytes, no precarga
ni almacena el cuerpo de audio.

### Ajuste de reproducción Android — Sprint 7

La IP de Render es rechazada por el proveedor para reproducción aunque autenticación,
catálogo y playlists funcionen. Android utiliza por ello un `PlaybackSourceResolver`
nativo y entrega la URL efímera directamente a `just_audio`. Se ejecuta una sola
extracción a la vez, se conservan como máximo tres resoluciones en RAM y el audio se
solicita por HTTP Range, sin descargar la canción completa ni escribirla en disco.
La optimización de latencia reutiliza un cliente HTTP con pool acotado, calienta
extractor, sesión y reproductor tras autenticar, y anticipa únicamente metadatos de
la primera búsqueda estable y de la siguiente pista. Una reproducción solicitada
cancela la anticipación obsoleta y las solicitudes iguales comparten resolución.
Las métricas registran etapas y duraciones, nunca IDs, tokens ni URLs.
En la validación física del 12 de noviembre, 20 inicios anticipados midieron p50
0,512 s y p95 0,588 s; 20 cambios de cola midieron p50 0,620 s y p95 0,865 s.
Veinte selecciones calientes sin anticipación midieron p50 1,601 s y p95 1,723 s,
por lo que ese objetivo continúa abierto. La configuración Android de `just_audio`
espera 250 ms para iniciar y limita el buffer objetivo a 1 MiB; no se añadió caché
de audio ni proxy local.

La reproducción completa, seek, pausa/reanudación, segundo plano, pantalla apagada
y controles multimedia quedaron verificados en el teléfono físico. El PSS estable
subió 37.176 KiB (36,3 MiB), por encima del presupuesto de 30 MiB, así que la
optimización todavía no está aceptada. El APK ARM64 optimizado mide 22.369.054 bytes,
74.643 bytes más que la línea base y dentro del presupuesto de 24 MB.
