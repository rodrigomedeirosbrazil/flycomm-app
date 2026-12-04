# Sala pela frequência — plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Objetivo:** na rampa, o piloto entra na sala digitando os 6 números da frequência, como faz no rádio. Se houver mais de uma sala nessa frequência, ele escolhe pelo nome e por quem está dentro.

**Arquitetura:** quem cria a sala escolhe a frequência (obrigatória) e pode dar um nome (opcional). O servidor ganha uma busca por frequência e uma entrada pelo id da sala. O app troca "Entrar por código" por "Entrar na frequência". O código de convite continua existindo no servidor, mas sai da interface. É um protótipo: nada de localização, presença online ou opção de esconder a sala. Isso fica para a refatoração, se o uso crescer.

**Tecnologias:** Laravel 13 + Pest (`flycomm-server`), Flutter (`flycomm-app`), specs em `flycomm`.

**Spec:** `flycomm/docs/superpowers/specs/2026-12-03-sala-pela-frequencia-design.md`, escrita na Tarefa 1. Ela revisa a §3 ("Entrada por código curto") e a tabela da API da spec da Fase 2.

## Decisões (vêm da conversa com o Rodrigo, 03/12)

- **D1. Frequência são 6 dígitos em kHz.** `148180` é 148,180 MHz e vira `frequency_hz = 148180000`. Ela é obrigatória para criar a sala. Pode ser trocada, mas não limpa. Canais de 12,5 kHz (148,1875) ficam de fora, e isso foi aceito.
- **D2. Nome opcional.** Sem nome, o app mostra a frequência formatada (`148.180`).
- **D3. Busca:** `GET /rooms/search?frequency_hz=148180000` devolve as salas daquela frequência que têm pelo menos 1 membro, em `data`, ordenadas por `updated_at` decrescente, no máximo 20. "Ativa" é a ordem, não um filtro: criar, entrar, renomear e mandar mensagem atualizam o `updated_at`.
- **D4. Entrada pelo id:** `POST /rooms/{room}/join`, idempotente, para quem ainda não é membro.
- **D5. Código de convite:** fica intocado no servidor (coluna, geração e `POST /rooms/join`). O app para de mostrá-lo. A remoção fica para a refatoração.
- **D6. A lista de escolha** mostra o nome (ou a frequência), até 3 `display_name` e "e mais N".

## Restrições globais

- Specs são espelho: a mudança de contrato é commit no `flycomm`, e depois `cp` para `flycomm-server/docs/specs/` e `flycomm-app/docs/specs/`. Nunca edite a cópia.
- Frequência é inteiro em Hz, nunca float. Faixas válidas: `config('flycomm.frequency_bands')`, 136–174 MHz e 400–470 MHz.
- A sala é plana: qualquer membro renomeia e muda a frequência, e todo vínculo é `role = member`.
- O app desenvolve contra o servidor de verdade (`make up` + `make fresh`), sem mocks. Os testes de integração rodam com os `--dart-define` de `FLYCOMM_*`, um arquivo por vez.

## O que revisar com atenção

1. **Piloto digita como se escreve frequência** (`148.180`, `148 180`): tem que valer `148180`. Teste na Tarefa 5.
2. **Frequência fora da faixa** (`200000`): a mensagem do servidor (`ApiException.message`) aparece para o piloto, e não `ApiException(422): …`. Verificação manual na Tarefa 8.
3. **Sala em que todo mundo saiu** continua com a frequência: não pode aparecer na busca. Teste na Tarefa 3.
4. **Piloto que já é membro da sala encontrada**: entrar de novo não falha nem duplica, só abre a sala. Teste na Tarefa 3.
5. **`room.updated` com `name: null`** chegando com a sala aberta: não pode quebrar a tela. Teste na Tarefa 5.

---

### Tarefa 1: Spec no `flycomm` e espelhos

**Arquivos:**
- Criar: `flycomm/docs/superpowers/specs/2026-12-03-sala-pela-frequencia-design.md`
- Copiar para: `flycomm-server/docs/specs/` e `flycomm-app/docs/specs/`
- Modificar: `flycomm-app/CLAUDE.md` (lista de leitura) e `flycomm-server/CLAUDE.md` (invariante "Frequência é inteiro em Hz, nullable")

- [ ] **Passo 1: escrever a spec**, curta, no formato das irmãs. Seções: o problema (a pergunta "qual sala?" na rampa, respondida como a frequência do rádio); D1–D6 com as razões desta conversa; o que ela revisa na spec da Fase 2 (§3: a frequência deixa de ser só informativa e passa a ser obrigatória na criação; "Entrada por código curto" sai da interface; nome opcional; tabela da API ganha as duas rotas de D3 e D4); fora de escopo, para a refatoração (localização, presença online, sala escondida da busca, canais de 12,5 kHz, remoção do código de convite).
- [ ] **Passo 2: copiar e conferir**

Execute: `for r in flycomm-server flycomm-app; do cp flycomm/docs/superpowers/specs/2026-12-03-sala-pela-frequencia-design.md $r/docs/specs/ && diff -q flycomm/docs/superpowers/specs/2026-12-03-sala-pela-frequencia-design.md $r/docs/specs/2026-12-03-sala-pela-frequencia-design.md && echo "$r ok"; done` (a partir de `~/dev`).
Esperado: `flycomm-server ok` e `flycomm-app ok`.

- [ ] **Passo 3: atualizar os dois CLAUDE.md.** No app, a spec nova entra na lista de leitura logo depois da só-internet. No servidor, a linha passa a ser "Frequência é inteiro em Hz, obrigatória na criação (nullable no banco, por salas antigas). Nunca float."
- [ ] **Passo 4: commit nos três repos.** No `flycomm`: `spec: a sala é achada pela frequência`. No servidor e no app: `docs: espelha a spec da sala pela frequência`. Atenção: o `flycomm-server` já tinha a cópia da spec da Fase 2 modificada sem commit, idêntica à do `flycomm`. Pergunte ao Rodrigo antes de incluí-la no mesmo commit.

---

### Tarefa 2 (servidor): nome opcional, frequência obrigatória

**Arquivos:**
- Criar: `database/migrations/2026_12_03_130000_make_rooms_name_nullable.php`
- Modificar: `app/Http/Requests/StoreRoomRequest.php`, `app/Http/Requests/UpdateRoomRequest.php`, `app/Http/Controllers/RoomController.php:36` (`$data['name'] ?? null`)
- Testar: `tests/Feature/RoomCreateTest.php`, `tests/Feature/RoomUpdateTest.php`, `tests/Feature/RoomSchemaTest.php`

**Interfaces:**
- Produz: `POST /rooms` com `name` opcional (`nullable|string|min:1|max:80`) e `frequency_hz` obrigatório. `PATCH /rooms/{room}` com `name` `sometimes|nullable` e `frequency_hz` `sometimes|required`. `RoomResource.name` pode ser `null`.

- [ ] **Passo 1: ajustar os testes.**
  - `RoomCreateTest`: "cria sala sem frequência" vira `it('recusa sala sem frequência')`, que espera `assertStatus(422)` e `assertJsonValidationErrors('frequency_hz')`.
  - `RoomCreateTest`: "recusa nome vazio" vira `it('cria sala sem nome')`, com `postJson('/rooms', ['frequency_hz' => 148_180_000])` respondendo `assertCreated()` e `assertJsonPath('name', null)`.
  - Os outros testes de criação passam a enviar `frequency_hz`.
  - `RoomUpdateTest`: "limpa a frequência…" vira `it('recusa limpar a frequência')`, com `patchJson(..., ['frequency_hz' => null])` respondendo `assertStatus(422)`, e `it('tira o nome da sala')`, com `['name' => null]` respondendo `assertJsonPath('name', null)`.
- [ ] **Passo 2:** `make test`. Esperado: os testes novos falham.
- [ ] **Passo 3: implementar** a migration (`$table->string('name', 80)->nullable()->change()`, com o `down` revertendo), as regras de validação e o `?? null` no controller.
- [ ] **Passo 4:** `make test && make lint && make stan`. Esperado: tudo verde.
- [ ] **Passo 5: commit** `feat: a sala nasce com frequência e o nome é opcional`

---

### Tarefa 3 (servidor): busca por frequência e entrada pelo id

**Arquivos:**
- Modificar: `routes/api.php`, `app/Http/Controllers/RoomController.php` (novo `search`), `app/Http/Controllers/RoomMembershipController.php` (novo `joinById`), `app/Http/Controllers/MessageController.php` (`$room->touch()` depois de gravar)
- Criar: `app/Http/Requests/SearchRoomsRequest.php` (`frequency_hz`: `required|integer`)
- Testar: criar `tests/Feature/RoomSearchTest.php`; modificar `tests/Feature/RoomMembershipTest.php` e `tests/Feature/MessageUploadTest.php`

**Interfaces:**
- Produz: `GET /rooms/search?frequency_hz=<int>`, que devolve `{"data": [RoomResource…]}`, e `POST /rooms/{room}/join`, que devolve `RoomResource`. As duas ficam em `auth:sanctum` e **fora** de `room.member`. Nomes de rota: `rooms.search` e `rooms.join-by-id`.

- [ ] **Passo 1: escrever `RoomSearchTest`.**
  - `it('acha as salas da frequência')`: duas salas em 148.180 e uma em 145.550. A busca por `148180000` devolve só as duas.
  - `it('a mais recente vem primeiro')`: a ordem segue `updated_at` decrescente. Use `travel` ou `touch` para separar os carimbos.
  - `it('não mostra sala vazia')`: uma sala em 148.180 sem membros não aparece.
  - `it('acha sala da qual não sou membro')`.
  - `it('devolve no máximo 20')`.
  - `it('exige frequency_hz')`: responde 422.
- [ ] **Passo 2: acrescentar a `RoomMembershipTest`.**
  - `it('entra na sala pelo id')`: `postJson("/rooms/{$room->id}/join")` responde `assertOk()`, e depois `hasMember` é `true`.
  - `it('entrar pelo id é idempotente')`: duas chamadas resultam em `members()->count() === 1`.
  - `it('entrar atualiza a atividade da sala')`: o `updated_at` avança.
  - `it('responde 404 para sala inexistente')`.
- [ ] **Passo 3: acrescentar a `MessageUploadTest`** `it('mensagem atualiza a atividade da sala')`.
- [ ] **Passo 4:** `make test`. Esperado: os testes novos falham.
- [ ] **Passo 5: implementar.**
  - `search`: `Room::where('frequency_hz', …)->has('members')->with('members')->orderByDesc('updated_at')->limit(20)->get()`, devolvido por `RoomResource::collection`.
  - `joinById`: o mesmo `syncWithoutDetaching` do `join` atual, seguido de `$room->touch()`.
  - Em `MessageController::store`: `$room->touch()` depois de gravar.
  - Declare `/rooms/search` antes de qualquer rota `/rooms/{room}` com GET.
- [ ] **Passo 6:** `make test && make lint && make stan`. Esperado: tudo verde.
- [ ] **Passo 7: commit** `feat: busca de salas pela frequência e entrada pelo id`

---

### Tarefa 4 (servidor): seed com duas salas na mesma frequência

**Arquivos:**
- Modificar: `database/seeders/DemoSeeder.php`, `tests/Feature/DemoSeedTest.php`

- [ ] **Passo 1: ajustar `DemoSeedTest`**: `Room::count()` passa de 2 para 3. Acrescente uma sala **sem nome** em `145_550_000` com só a Marina como membro.
- [ ] **Passo 2:** `make test`. Esperado: falha.
- [ ] **Passo 3: acrescentar a sala ao seeder.** `invite_code` `FLY-3FLY`, porque a coluna continua obrigatória e única.
- [ ] **Passo 4:** `make test && make fresh`. Esperado: verde e seed aplicado. Buscar 145.550 agora devolve "Voo de domingo" e a sala sem nome. É o caso da lista.
- [ ] **Passo 5: commit** `feat: o seed tem duas salas na mesma frequência`

---

### Tarefa 5 (app): frequência digitada e sala sem nome

**Arquivos:**
- Criar: `lib/room/frequency.dart`, `test/room/frequency_test.dart`, `test/room/models_test.dart`
- Modificar: `lib/room/models.dart` (`Room.name` passa a `String?` e ganha `title`), `lib/room/reverb_client.dart:187-191` (`name: data['name'] as String?, clearName: data['name'] == null`), e os usos de `.name` de sala em `lib/ui/rooms_screen.dart` e `lib/ui/room_screen.dart` trocados por `.title`, para compilar
- Testar também: `test/room/reverb_client_test.dart`

**Interfaces:**
- Produz:
  - `int? frequencyHzFromDigits(String input)`: ignora tudo que não é dígito e devolve `digits * 1000` quando sobram exatamente 6 dígitos; senão devolve `null`.
  - `String formatFrequency(int hz)`: `148180000` vira `'148.180'`.
  - `String get title` em `Room`: `name ?? formatFrequency(frequencyHz!)`. Se as duas forem nulas, o que só acontece com salas antigas, devolve `'Sala sem nome'`.
  - `Room.copyWith` ganha `bool clearName = false`, no mesmo padrão de `clearFrequency`.

- [ ] **Passo 1: escrever os testes.**
  - `frequency_test`:
    - `expect(frequencyHzFromDigits('148180'), 148180000)`, e o mesmo para `'148.180'` e `' 148 180 '`.
    - `expect(frequencyHzFromDigits('14818'), isNull)`, e o mesmo para `'1481800'` e `''`.
    - `expect(formatFrequency(145550000), '145.550')`.
  - `models_test`: `Room.fromJson` com `'name': null` e `'frequency_hz': 148180000` resulta em `title == '148.180'`.
  - `reverb_client_test`: um `room.updated` com `name: null` emite a sala com `name == null` e não lança exceção.
- [ ] **Passo 2:** `flutter test test/room/frequency_test.dart test/room/models_test.dart test/room/reverb_client_test.dart`. Esperado: FAIL.
- [ ] **Passo 3: implementar.**
- [ ] **Passo 4:** `flutter analyze && flutter test`. Esperado: tudo verde. O campo do diálogo de renomear continua começando com `name ?? ''`.
- [ ] **Passo 5: commit** `feat: a sala sem nome aparece pela frequência`

---

### Tarefa 6 (app): repository busca e entra pelo id

**Arquivos:**
- Modificar: `lib/room/room_repository.dart`, `test/integration/rooms_test.dart`

**Interfaces:**
- Consome: `Room` da Tarefa 5.
- Produz:
  - `Future<Room> create({String? name, required int frequencyHz})`: omite `name` quando ele é nulo.
  - `Future<List<Room>> searchByFrequency(int frequencyHz)`: lê `data`, como `mine()`.
  - `Future<Room> joinRoom(int roomId)`.
  - `update` ganha `bool clearName = false`, que envia `'name': null`, no mesmo padrão de `clearFrequency`. O `clearFrequency` fica, embora o servidor agora recuse limpar a frequência: o teste de 422 usa esse caminho.
  - `join(String inviteCode)` fica: os testes de integração usam essa rota para preparar o estado.

- [ ] **Passo 1: ajustar `rooms_test`.**
  - "frequência é inteiro em Hz e pode ser limpa" passa a esperar `isValidation` ao limpar.
  - `test('busca pela frequência acha as duas salas do seed')`: `searchByFrequency(145550000)` devolve 2 salas ou mais, e alguma delas tem `name == null`.
  - `test('entra pelo id')`: busca, faz `joinRoom(sala.id)` e `members` passa a conter o Rodrigo.
  - `test('cria sala sem nome')`: `create(frequencyHz: 148180000)` resulta em `name` nulo e `title == '148.180'`.
- [ ] **Passo 2:** rodar `flutter test test/integration/rooms_test.dart` com os `--dart-define` e o servidor da Tarefa 4 de pé. Esperado: FAIL.
- [ ] **Passo 3: implementar.**
- [ ] **Passo 4:** rodar o mesmo comando. Esperado: PASS. Depois `flutter test test/integration`, um arquivo por vez, para ver que nada mais quebrou.
- [ ] **Passo 5: commit** `feat: o app busca a sala pela frequência e entra pelo id`

---

### Tarefa 7 (app): campo de 6 dígitos, como num autenticador

O piloto vê 6 caixas e só o teclado numérico abre. Cada dígito digitado avança para a caixa seguinte, e o apagar volta. Ao completar o sexto dígito, o campo dispara sozinho, como num app de autenticação de dois fatores. Isso também resolve o teclado numérico do iOS, que não tem tecla de confirmar.

**Como implementar:** **um único `TextField` invisível** cobrindo 6 caixas desenhadas, e não 6 `TextField` com foco pulando entre eles. Com 6 campos, o apagar numa caixa vazia não gera `onChanged` no Android, e colar `148.180` cairia inteiro numa caixa só. Com um campo só, o apagar e o colar já funcionam de graça. Não use pacote de terceiros: são poucas linhas.

**Arquivos:**
- Criar: `lib/ui/frequency_field.dart`, `test/ui/frequency_field_test.dart`

**Interfaces:**
- Produz: `FrequencyField({Key? key, required ValueChanged<String> onCompleted, ValueChanged<String>? onChanged})`, um `StatefulWidget`. O `TextField` interno tem `autofocus: true`, `keyboardType: TextInputType.number`, `inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)]` e `autofillHints: null`. Um ponto fixo entre a 3ª e a 4ª caixa mostra o formato `148.180`. A caixa da próxima posição fica destacada. `onCompleted` recebe os 6 dígitos.

- [ ] **Passo 1: escrever `frequency_field_test`** (`testWidgets`).
  - `'digitar 148180 dispara onCompleted com os 6 dígitos'`: `enterText(find.byType(TextField), '148180')` resulta em `completed == '148180'`.
  - `'colar 148.180 vira 148180'`: o `enterText` com ponto também resulta em `completed == '148180'`.
  - `'menos de 6 dígitos não dispara'`: `'14818'` resulta em `completed == null`.
  - `'mostra cada dígito na sua caixa'`: depois de `'148'`, `find.text('1')`, `find.text('4')` e `find.text('8')` encontram um widget cada.
  - `'só abre o teclado numérico'`: o `TextField` tem `keyboardType == TextInputType.number`.
- [ ] **Passo 2:** `flutter test test/ui/frequency_field_test.dart`. Esperado: FAIL.
- [ ] **Passo 3: implementar.**
- [ ] **Passo 4:** `flutter test test/ui/frequency_field_test.dart && flutter analyze`. Esperado: PASS.
- [ ] **Passo 5: commit** `feat: o campo da frequência tem 6 caixas, como um autenticador`

---

### Tarefa 8 (app): telas

**Arquivos:**
- Modificar: `lib/ui/rooms_screen.dart`, `lib/ui/room_screen.dart`

**Interfaces:**
- Consome: `frequencyHzFromDigits`, `formatFrequency`, `Room.title` (Tarefa 5), `create`, `searchByFrequency` e `joinRoom` (Tarefa 6), `FrequencyField` (Tarefa 7).

- [ ] **Passo 1: `rooms_screen.dart`.**
  - O FAB vira **"Entrar na frequência"**. Ele abre um diálogo com o `FrequencyField`, sem botão de confirmar: o `onCompleted` fecha o diálogo e segue.
  - Com a frequência, chama `searchByFrequency`:
    - **0 salas:** diálogo "Ninguém na 148.180. Criar sala?", com o nome opcional, e chama `create`.
    - **1 sala:** confirmação "Entrar em **{title}**?" com os nomes.
    - **2 ou mais:** lista para escolher.
  - Cada item mostra o `title` e uma linha "Ana, Beto, Tiago e mais 3" (D6). Depois da escolha: `joinRoom`, `_reload()` e `_openRoom`.
  - O diálogo de **Nova sala** ganha o `FrequencyField`, obrigatório, e o nome passa a ser opcional. Aqui o campo **não** envia sozinho: o `onChanged` guarda os dígitos e o botão Criar fica habilitado quando `frequencyHzFromDigits` não devolve `null`. Ordem dos campos: frequência primeiro, nome depois. O `autofocus` do nome sai, para o campo da frequência abrir o teclado numérico.
  - Na lista, o `trailing` mostra `formatFrequency` no lugar do código, e o `onLongPress` de copiar sai. O título passa a `room.title`.
  - Os erros mostram `error is ApiException ? error.message : '$error'`.
- [ ] **Passo 2: `room_screen.dart`.**
  - Sai o item "Código de convite" e o `_showInviteCode`.
  - Os títulos passam a `title`.
  - Renomear com o campo vazio chama `update(..., clearName: true)` (Tarefa 6).
- [ ] **Passo 3:** `flutter analyze && flutter test`. Esperado: sem avisos novos e verde.
- [ ] **Passo 4: verificar à mão** nos dois aparelhos, com `make fresh` (veja a memória de instalação: `flutter install` apaga o histórico).
  - (a) Digitar `145.550` mostra a lista com "Voo de domingo" e "145.550 (Marina)".
  - (b) Escolher a sala abre a sala, e o outro aparelho vê o membro novo.
  - (c) `148180` sem sala oferece criar, sem nome, e a sala aparece como "148.180".
  - (d) O segundo aparelho digita `148180` e recebe a confirmação de uma sala só.
  - (e) Criar com `200000` mostra a mensagem de faixa do servidor.
  - (f) Nos dois sistemas, só o teclado numérico abre; cada dígito avança uma caixa; apagar volta; o sexto dígito busca sem tocar em mais nada.
- [ ] **Passo 5: commit** `feat: entrar na sala pela frequência, como no rádio`
