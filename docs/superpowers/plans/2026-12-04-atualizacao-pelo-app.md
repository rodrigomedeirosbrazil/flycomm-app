# Atualização do app pelo GitHub (Android) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** O app Android do CI descobre que há release mais novo no GitHub, avisa em "Minhas salas", e — se o piloto pedir — baixa, confere o SHA-256 e entrega o APK ao instalador do sistema, sem nunca instalar sozinho nem com mensagem esperando para subir.

**Architecture:** Módulo novo `lib/update/`: funções puras (tag → `versionCode`, leitura do JSON do release), um cliente do GitHub sobre `dio`, um canal nativo `flycomm/update` em Kotlin (versão instalada, permissão de instalar, `ACTION_VIEW` via `FileProvider`) e um `UpdateController` que é a máquina de estados, testável com fakes. A UI (banner, diálogo modal de download, linha na Configuração) só observa o controller. O controller mora no `AppScope` e só existe com `FLYCOMM_UPDATES=github` em Android.

**Tech Stack:** Flutter 3.47.3, `dio` (já dependência), `crypto` ^3.0.7 (hoje transitiva, vira direta), Kotlin `MethodChannel`, `androidx.core.content.FileProvider`.

**Spec:** [docs/superpowers/specs/2026-12-04-atualizacao-pelo-app-design.md](../specs/2026-12-04-atualizacao-pelo-app-design.md)

## Global Constraints

- Nada fala com o `flycomm-server`; se surgir necessidade de campo de versão no servidor, **pare e avise** (é contrato).
- Fonte: `GET https://api.github.com/repos/rodrigomedeirosbrazil/flycomm-app/releases/latest`, sem token.
- Tag `AAAA-MM-DD.N` → `versionCode` `AAAAMMDDNN`, N ≤ 99 (mesma regra do `release.yml`). Nova ⇔ código do release **>** instalado.
- Asset: exatamente um cujo nome termina em `.apk`, com `digest` `sha256:<hex>`. Qualquer outra forma = "sem versão nova".
- A feature só existe com `--dart-define=FLYCOMM_UPDATES=github` **e** `Platform.isAndroid`. Sem isso: sem checagem, sem banner, sem linha na Configuração.
- Qualquer segmento pendente no `MessageUploader` (fresco ou atrasado) bloqueia download e instalação. Texto: "Ainda há mensagens subindo. Tente de novo em instantes." — sem número.
- O instalador só abre como resposta direta a um toque em "Minhas salas" ou na Configuração. Nunca sozinho, nunca dentro da sala.
- Download em diálogo **modal** (não fecha com voltar nem tocando fora), com progresso em MB e "Cancelar". Arquivo parcial é apagado em qualquer falha ou cancelamento.
- Checagem automática: uma vez por abertura, falha silenciosa. Checagem manual: falha visível. "Agora não" vale até a próxima abertura (não persiste).
- Nenhum texto sugere desinstalar.
- Builds de bancada desta feature compilam com os quatro `--dart-define` de sempre (ver memória de instalação); nunca `flutter install`.

## Review Focus

1. **APK guardado e release mais novo publicado depois** — reabrir o app com `<código antigo>.apk` no cache e um release ainda mais novo no GitHub deve apagar o antigo e oferecer o novo, nunca instalar o antigo. (Task 5, teste `stale cached apk is replaced by newer release`.)
2. **Cancelar ou cair a rede no meio do download** — não pode sobrar arquivo que, na próxima abertura, passe por "baixado". (Task 5, teste `cancel deletes partial file and returns to available`.)
3. **GitHub responde 403 de limite de taxa ou HTML** — na abertura, nada aparece e nada lança; na manual, mensagem de erro. (Task 3, teste `non-200 throws UpdateCheckFailed`; Task 5, teste `startup check swallows failures`.)
4. **Piloto volta da tela de permissão sem autorizar** — volta a "disponível", sem erro e sem baixar. (Task 5, teste `denied permission returns to available without download`.)
5. **Mensagem começa a subir entre o fim do download e o toque em Instalar** — o toque é recusado e o instalador não abre. (Task 5, teste `install is refused while uploads are pending`.)

---

## File Structure

| Arquivo | Responsabilidade |
|---|---|
| `lib/update/release_version.dart` | tag ↔ `versionCode`, puro |
| `lib/update/github_release.dart` | `AvailableRelease`, leitura do JSON, `GithubReleases` (HTTP) |
| `lib/update/apk_download.dart` | baixar para arquivo com progresso/cancelamento; conferir SHA-256 |
| `lib/update/update_platform.dart` | lado Dart do canal `flycomm/update` |
| `lib/update/update_controller.dart` | máquina de estados |
| `android/.../UpdateChannel.kt` | lado nativo do canal |
| `android/app/src/main/res/xml/update_paths.xml` | caminhos do `FileProvider` |
| `lib/ui/update_banner.dart` | banner em "Minhas salas" |
| `lib/ui/update_flow.dart` | ações de toque compartilhadas (Atualizar/Instalar) + diálogo modal |
| Modificados | `message_uploader.dart`, `env.dart`, `app_scope.dart`, `app.dart`, `rooms_screen.dart`, `settings_screen.dart`, `MainActivity.kt`, `AndroidManifest.xml`, `pubspec.yaml`, `.github/workflows/release.yml` |

---

### Task 1: `MessageUploader` expõe pendências observáveis

**Files:**
- Modify: `lib/room/message_uploader.dart` (`pendingCount`, `upload`, `_finish`)
- Test: `test/room/message_uploader_test.dart`

**Interfaces:**
- Produces: `ValueListenable<int> get pending` em `MessageUploader` (de `package:flutter/foundation.dart`). `pendingCount` continua existindo e passa a ler `pending.value`.

- [ ] **Step 1: Write the failing test** em `message_uploader_test.dart`, reusando o `setUp` existente:

```dart
test('pending notifies on enqueue and on outcome', () async {
  final seen = <int>[];
  final gate = Completer<RoomMessage>();
  final uploader = MessageUploader(
    clock: clock, budgets: budgets, history: history,
    publish: (_) => gate.future,
  );
  uploader.pending.addListener(() => seen.add(uploader.pending.value));
  // grave o segmento no histórico como os outros testes deste arquivo fazem
  final done = uploader.upload(segment);
  expect(uploader.pending.value, 1);
  gate.complete(acceptedMessage);
  await done;
  expect(uploader.pending.value, 0);
  expect(seen, [1, 0]);
});
```

Use o `segment`/`acceptedMessage` com os mesmos construtores que os testes vizinhos já usam.

- [ ] **Step 2:** `flutter test test/room/message_uploader_test.dart` → FAIL (`pending` não existe).
- [ ] **Step 3:** Um `ValueNotifier<int>` privado, atualizado com `_pending.length` depois de `_pending.add` e de `_pending.remove`. Comentário de uma linha: existe para a atualização do app saber que instalar agora mataria fala não entregue.
- [ ] **Step 4:** `flutter test test/room` → PASS.
- [ ] **Step 5: Commit** `feat: o uploader avisa quando a fila de saída muda`

---

### Task 2: tag ↔ `versionCode` e leitura do release

**Files:**
- Create: `lib/update/release_version.dart`, `lib/update/github_release.dart`
- Create: `test/update/fixtures/latest_release.json`
- Test: `test/update/release_version_test.dart`, `test/update/github_release_test.dart`

**Interfaces:**
- Produces:
  - `int? versionCodeFromTag(String tag)` — `null` se não bater `^\d{4}-\d{2}-\d{2}\.\d{1,2}$` ou N > 99.
  - `class AvailableRelease { final String tag; final int versionCode; final Uri apkUrl; final int sizeBytes; final String sha256; }` (`sha256` em hex minúsculo, sem o prefixo).
  - `AvailableRelease? parseLatestRelease(Map<String, dynamic> json)`.

- [ ] **Step 1:** Salvar o JSON real como fixture:

```bash
curl -s https://api.github.com/repos/rodrigomedeirosbrazil/flycomm-app/releases/latest > test/update/fixtures/latest_release.json
```

Conferir que tem `"tag_name": "2026-12-03.1"` e um asset `.apk` com `digest`.

- [ ] **Step 2: Write the failing tests**

```dart
// release_version_test.dart
expect(versionCodeFromTag('2026-12-03.1'), 2026120301);
expect(versionCodeFromTag('2026-09-15.6'), 2026091506);
expect(versionCodeFromTag('2026-12-03.42'), 2026120342);
expect(versionCodeFromTag('2026-12-03.100'), isNull);
expect(versionCodeFromTag('v1.2.3'), isNull);
expect(versionCodeFromTag('2026-12-03'), isNull);

// github_release_test.dart
test('real fixture parses', () {
  final r = parseLatestRelease(jsonDecode(File('test/update/fixtures/latest_release.json').readAsStringSync()))!;
  expect(r.tag, '2026-12-03.1');
  expect(r.versionCode, 2026120301);
  expect(r.apkUrl.toString(), 'https://github.com/rodrigomedeirosbrazil/flycomm-app/releases/download/2026-12-03.1/flycomm-2026-12-03.1.apk');
  expect(r.sizeBytes, 61575250);
  expect(r.sha256, '92e9eb35b0a6f3b5f9e4a8f98e851ea5719414aacc45f4a2bfd1766a171d6c25');
});
test('no apk asset -> null', ...);          // assets: []
test('two apk assets -> null', ...);
test('missing digest -> null', ...);
test('digest not sha256 -> null', ...);     // "md5:..."
test('bad tag -> null', ...);
```

Os casos negativos partem da fixture decodificada e alteram o mapa.

- [ ] **Step 3:** `flutter test test/update` → FAIL.
- [ ] **Step 4:** Implementar as duas funções. Usar `browser_download_url`, `size`, `digest` do asset.
- [ ] **Step 5:** `flutter test test/update` → PASS.
- [ ] **Step 6: Commit** `feat: o app lê a versão de um release do GitHub`

---

### Task 3: cliente do GitHub e download conferido

**Files:**
- Modify: `lib/update/github_release.dart`
- Create: `lib/update/apk_download.dart`
- Modify: `pubspec.yaml` (`crypto: ^3.0.7` em `dependencies`)
- Test: `test/update/github_release_test.dart`, `test/update/apk_download_test.dart`

**Interfaces:**
- Produces:
  - `class UpdateCheckFailed implements Exception { final String message; }`
  - `class GithubReleases { GithubReleases({Dio? dio}); Future<AvailableRelease> latest(); }` — 200 → `parseLatestRelease`; se ele devolver `null`, lança `UpdateCheckFailed('o release está num formato inesperado')` (spec §5.3: na manual isso aparece; na abertura é engolido como qualquer falha). Qualquer outro status, erro de rede ou corpo que não é objeto JSON → lança `UpdateCheckFailed`. `Dio` próprio (não o do `ApiClient`: outra base, sem `Authorization`), com `Accept: application/vnd.github+json` e timeouts de 10 s.
  - `Future<void> downloadApk({required Dio dio, required Uri url, required File to, required void Function(int received, int total) onProgress, required CancelToken cancel})` — baixa para `<to>.part` e renomeia para `to` só no fim; em qualquer erro ou cancelamento apaga o `.part` e relança.
  - `Future<bool> sha256Matches(File file, String expectedHex)` — lê em stream (`sha256.bind(file.openRead())`), não carrega 61 MB na memória.

- [ ] **Step 1: Write the failing tests.** Para o HTTP, injetar um `Dio` com `HttpClientAdapter` fake (classe de teste que implementa `fetch` e devolve `ResponseBody.fromString`/`fromBytes`). Testes:
  - `latest returns parsed release on 200` (corpo = fixture)
  - `non-200 throws UpdateCheckFailed` (403 com corpo de rate limit)
  - `html body throws UpdateCheckFailed`
  - `unexpected release shape throws UpdateCheckFailed` (fixture sem asset `.apk`)
  - `download writes file and reports progress` (bytes conhecidos; último `onProgress` com `received == total`)
  - `failed download leaves no file` (adapter lança no meio; nem `to` nem `to.part` existem)
  - `sha256Matches true/false` (arquivo com `'abc'`; hex `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad`)
- [ ] **Step 2:** `flutter pub get && flutter test test/update` → FAIL.
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** `flutter test test/update` → PASS.
- [ ] **Step 5: Commit** `feat: o app busca o release e baixa o APK conferindo o SHA-256`

---

### Task 4: canal nativo `flycomm/update`

**Files:**
- Create: `android/app/src/main/kotlin/br/com/medeirostec/flycomm/UpdateChannel.kt`
- Create: `android/app/src/main/res/xml/update_paths.xml`
- Modify: `MainActivity.kt`, `android/app/src/main/AndroidManifest.xml`
- Create: `lib/update/update_platform.dart`

**Interfaces:**
- Produces (Dart):

```dart
class InstalledVersion { final int versionCode; final String versionName; }
abstract class UpdatePlatform {
  Future<InstalledVersion> installedVersion();
  Future<bool> canInstall();
  /// Abre a tela "instalar apps desconhecidos" do flycomm e completa quando o
  /// piloto volta, com o valor de canInstall() daquele momento.
  Future<bool> requestInstallPermission();
  Future<void> install(File apk);
}
class MethodChannelUpdatePlatform implements UpdatePlatform { ... } // canal 'flycomm/update'
```

- Métodos do canal: `installedVersion` → `{versionCode: Long, versionName: String}`; `canInstall` → `Boolean`; `requestInstallPermission` → `Boolean`; `install` com `{path: String}` → `null`.

- [ ] **Step 1: Manifesto.** `<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>` com comentário curto (por que, e que é concedida pelo piloto uma vez). `<provider android:name="androidx.core.content.FileProvider" android:authorities="${applicationId}.updates" android:exported="false" android:grantUriPermissions="true">` com `meta-data android.support.FILE_PROVIDER_PATHS` → `@xml/update_paths`.
- [ ] **Step 2:** `update_paths.xml`: `<paths><cache-path name="updates" path="updates/"/></paths>`. O Dart grava em `getTemporaryDirectory()/updates/` — **conferir** no aparelho que `getTemporaryDirectory()` é o `context.cacheDir` (é o que o `path_provider` documenta para Android); se não for, ajustar o XML, não o Dart.
- [ ] **Step 3: `UpdateChannel.kt`**, no estilo do `AacEncoderChannel` (classe com `MethodChannel`, `dispose()`), recebendo a `Activity`:
  - `installedVersion`: `PackageManager.getPackageInfo(packageName, 0)`, `PackageInfoCompat.getLongVersionCode`, `versionName`.
  - `canInstall`: `packageManager.canRequestPackageInstalls()` (minSdk ≥ 26 no Flutter atual — conferir `flutter.minSdkVersion`; se < 26, devolver `true` abaixo de 26).
  - `requestInstallPermission`: `startActivityForResult(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")), REQUEST_CODE)`, guarda o `Result`; `onActivityResult(requestCode)` responde com `canRequestPackageInstalls()` (ignora o `resultCode`, que não é confiável aqui). Segunda chamada com uma pendente → `result.error("BUSY", …)`.
  - `install`: `FileProvider.getUriForFile(activity, "$packageName.updates", File(path))`, `Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")`, flags `FLAG_GRANT_READ_URI_PERMISSION or FLAG_ACTIVITY_NEW_TASK`, `startActivity`.
- [ ] **Step 4: `MainActivity`:** criar/descartar o `UpdateChannel` junto do `aacEncoder`, e `override fun onActivityResult(...)` que chama `super` e repassa ao canal.
- [ ] **Step 5:** `update_platform.dart` com a interface e a implementação por canal.
- [ ] **Step 6: Verificar build:** `flutter build apk --debug` com os quatro `--dart-define` locais → compila. (Sem teste automatizado: o canal é provado no aparelho na Task 8.)
- [ ] **Step 7: Commit** `feat: canal nativo para ler a versão e chamar o instalador`

---

### Task 5: `UpdateController` — a máquina de estados

**Files:**
- Create: `lib/update/update_controller.dart`
- Test: `test/update/update_controller_test.dart`

**Interfaces:**
- Consumes: `GithubReleases.latest()` (Task 3, via a função injetada abaixo), `downloadApk`/`sha256Matches` (Task 3), `UpdatePlatform` (Task 4), `MessageUploader.pending` (Task 1).
- Produces:

```dart
sealed class UpdateState {}
class UpToDate extends UpdateState {}                       // também "não verificado"
class Available extends UpdateState { final AvailableRelease release; }
class Downloading extends UpdateState { final AvailableRelease release; final int received; final int total; }
class ReadyToInstall extends UpdateState { final AvailableRelease release; final File apk; }

enum UpdateRefusal { uploadsPending, permissionDenied }

class UpdateController extends ChangeNotifier {
  UpdateController({
    required Future<AvailableRelease> Function() fetchLatest,
    required UpdatePlatform platform,
    required ValueListenable<int> pendingUploads,
    required Directory updatesDir,
    required Future<void> Function({required Uri url, required File to,
        required void Function(int, int) onProgress, required CancelToken cancel}) download,
    Future<bool> Function(File, String)? verify,   // default sha256Matches
  });
  UpdateState get state;
  InstalledVersion? get installed;
  bool get dismissed;                       // "Agora não" nesta abertura
  bool get blockedByUploads;                // pendingUploads.value > 0; notifica quando muda
  Future<void> checkOnStart();              // nunca lança
  Future<AvailableRelease?> checkManually(); // lança UpdateCheckFailed
  void dismiss();
  Future<UpdateRefusal?> startUpdate();     // Available -> (permissão) -> Downloading -> Ready/Available
  void cancelDownload();
  Future<UpdateRefusal?> install();         // só de ReadyToInstall
}
class ApkCorrupted implements Exception {}
```

Regras que os testes fixam:
- `checkOnStart`: lê `installed`; apaga de `updatesDir` todo `<código>.apk` com código ≤ instalado; busca o latest (erro → fica `UpToDate`, sem lançar); se houver release novo e `updatesDir/<código>.apk` existir e `verify` bater → `ReadyToInstall`, senão apaga esse arquivo e fica `Available`. Arquivos de código diferente do latest também são apagados.
- `startUpdate`: só de `Available`. Pendências > 0 → `uploadsPending`, estado não muda. `canInstall` falso → `requestInstallPermission`; falso → `permissionDenied`, estado `Available`. Depois `Downloading` com progresso, `verify`; falha de verificação → apaga, `Available`, lança `ApkCorrupted`; erro de download → `Available`, relança; cancelado → `Available`, sem lançar.
- Ao terminar o download, sempre `ReadyToInstall` (o diálogo é que decide se oferece instalar já). **O controller nunca chama `platform.install` sem `install()` ser chamado.**
- `install`: pendências > 0 → `uploadsPending`, nada abre. Senão `platform.install(apk)`.
- `dismiss` só esconde; um novo `checkManually` com versão nova zera `dismissed`.

- [ ] **Step 1: Write the failing tests** com fakes (`FakePlatform` gravando chamadas, `ValueNotifier<int>` para pendências, `Directory.systemTemp.createTempSync`, `download` fake que escreve bytes e chama `onProgress`). Um teste por regra acima, mais os da Review Focus:
  - `startup check swallows failures`
  - `stale cached apk is replaced by newer release`
  - `valid cached apk goes straight to ReadyToInstall`
  - `cancel deletes partial file and returns to available`
  - `denied permission returns to available without download`
  - `checksum mismatch deletes file and throws ApkCorrupted`
  - `startUpdate refused while uploads are pending`
  - `install is refused while uploads are pending` (pendências passam a 1 depois do download; `install()` → `uploadsPending`; `platform.installCalls` vazio)
  - `download completion never opens installer by itself`
  - `same or older release is UpToDate` (instalado 2026120301, latest 2026120301)
- [ ] **Step 2:** `flutter test test/update/update_controller_test.dart` → FAIL.
- [ ] **Step 3:** Implementar. Arquivo final `updatesDir/<versionCode>.apk`.
- [ ] **Step 4:** `flutter test test/update` → PASS.
- [ ] **Step 5: Commit** `feat: a máquina de estados da atualização`

---

### Task 6: ligar no app (só build do CI, só Android)

**Files:**
- Modify: `lib/env.dart`, `lib/ui/app_scope.dart`, `lib/app.dart`
- Modify: `.github/workflows/release.yml`
- Test: `test/env_test.dart`

**Interfaces:**
- Produces: `Env.updatesEnabled` (`bool`, `String.fromEnvironment('FLYCOMM_UPDATES') == 'github'`); `AppScope.updates` (`UpdateController?`, nulo quando desligado).

- [ ] **Step 1: Failing test** em `env_test.dart`: sem o define, `Env.updatesEnabled` é `false`.
- [ ] **Step 2:** Implementar `Env.updatesEnabled`; `AppScope` ganha `final UpdateController? updates` com comentário: nulo em iOS e em build que não veio do CI, e por que (§5.2 da spec).
- [ ] **Step 3:** Em `_BootstrapState._start`, quando `Env.updatesEnabled && Platform.isAndroid`: criar o controller com `GithubReleases().latest`, `MethodChannelUpdatePlatform()`, `uploader.pending`, `Directory('${(await getTemporaryDirectory()).path}/updates')..createSync(recursive: true)`, e `downloadApk` com um `Dio` próprio. **Não** chamar `checkOnStart` aqui (é da Task 7, depois que a lista aparece). O uploader precisa ser criado antes do `AppScope` para ser passado aos dois.
- [ ] **Step 4:** `release.yml`: acrescentar `--dart-define=FLYCOMM_UPDATES=github` ao `flutter build apk`, e `test/update` à linha `flutter test test/audio test/history test/room test/ui`.
- [ ] **Step 5:** `flutter analyze --no-fatal-infos && flutter test test/audio test/history test/room test/ui test/update test/env_test.dart` → PASS.
- [ ] **Step 6: Commit** `feat: a atualização liga só no build do CI, em Android`

---

### Task 7: a interface

**Files:**
- Create: `lib/ui/update_banner.dart`, `lib/ui/update_flow.dart`
- Modify: `lib/ui/rooms_screen.dart`, `lib/ui/settings_screen.dart`
- Test: `test/ui/update_banner_test.dart`

**Interfaces:**
- Consumes: `AppScope.updates`, `UpdateController` (Task 5).
- Produces:
  - `class UpdateBanner extends StatelessWidget { const UpdateBanner({required UpdateController controller}); }` — `ListenableBuilder`; nada quando `UpToDate` ou `dismissed`.
  - `Future<void> runUpdate(BuildContext context, UpdateController c)` e `Future<void> runInstall(BuildContext context, UpdateController c)` em `update_flow.dart`, usadas pelo banner e pela Configuração.

Texto fixado pela spec:
- Banner `Available`: "Versão nova disponível: `<tag>`" / "Você está na `<installed.versionName>`. ≈ `<MB>` MB." / [Agora não] [Atualizar].
- Banner `ReadyToInstall`: mesma primeira linha / "Baixada." / [Agora não] [Instalar].
- Recusa por pendências: SnackBar "Ainda há mensagens subindo. Tente de novo em instantes."
- Antes de pedir permissão: diálogo "O Android precisa que você autorize o flycomm a instalar atualizações. É só desta vez." [Cancelar] [Continuar].
- Diálogo de download: `barrierDismissible: false` + `PopScope(canPop: false)`; "Baixando `<tag>`", `LinearProgressIndicator`, "`<x>` de `<y>` MB", [Cancelar].
- Fim do download sem pendências: o diálogo fecha e mostra [Instalar agora] (toque do piloto → `runInstall`). Com pendências: "Baixada. Instale quando as mensagens terminarem de subir." [OK].
- Corrompido: "O download veio corrompido. Tente de novo." Erro de rede: "O download parou. Tente de novo."

- [ ] **Step 1: Failing widget tests** (`update_banner_test.dart`, controller com fakes da Task 5):
  - `hidden when up to date`
  - `shows version, installed version and size when available`
  - `Agora não hides banner`
  - `ReadyToInstall shows Instalar`
- [ ] **Step 2:** `flutter test test/ui/update_banner_test.dart` → FAIL.
- [ ] **Step 3:** Implementar banner e `update_flow.dart`.
- [ ] **Step 4:** `RoomsScreen`: banner no topo do corpo quando `scope.updates != null`; `checkOnStart()` uma vez, em `initState` via `addPostFrameCallback` (não em `didChangeDependencies`, que roda a cada `_reload`). Nada disso em `RoomScreen`.
- [ ] **Step 5:** `SettingsScreen`, seção Diagnóstico, só com `scope.updates != null`: `_Row('Versão', installed.versionName)`; botão "Verificar atualização" → `checkManually()`; resultado: "Você já está na mais nova." / mostra o mesmo [Atualizar]/[Instalar] / "Não deu para verificar: `<message>`".
- [ ] **Step 6:** `flutter analyze --no-fatal-infos && flutter test test/ui test/update` → PASS.
- [ ] **Step 7: Commit** `feat: aviso de versão nova em Minhas salas e na Configuração`

---

### Task 8: aceitação no aparelho

Precisa de dois releases (spec §8). Nada aqui é código; é o roteiro, e o resultado vai para o PR.

- [ ] **Step 1:** Com tudo integrado, publicar a tag N (procedimento normal do `release.yml`) e instalar no Samsung SM-A125M pelo caminho de hoje (navegador ou `adb install -r`).
- [ ] **Step 2:** Publicar a tag N+1.
- [ ] **Step 3:** Percorrer os 6 itens da §8 da spec no aparelho, pelo app, sem `adb`, e anotar o resultado de cada um.
- [ ] **Step 4:** Conferir depois do item 4: `versionCode` novo (`adb shell dumpsys package br.com.medeirostec.flycomm | grep versionCode`) e histórico intacto.
