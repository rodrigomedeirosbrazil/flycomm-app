# Design: Só internet — o piloto de mãos ocupadas, o resgate e o registro do voo

Redefine a direção do sistema. Revisa [2026-09-12-app-piloto-sala-radio-design.md](2026-09-12-app-piloto-sala-radio-design.md) e [2026-09-13-fase-2-sala-e-backend-design.md](2026-09-13-fase-2-sala-e-backend-design.md) nos pontos listados na §10, e **arquiva** [2026-09-16-fase-1-ponte-ble-design.md](2026-09-16-fase-1-ponte-ble-design.md) e [2026-09-17-radio-first-design.md](2026-09-17-radio-first-design.md) inteiras.

Convenção, a mesma da spec de 17/09: a prosa é em português; **todo artefato de desenvolvimento é em inglês** — identificadores, constantes de protocolo, nomes de campo, mensagens de log e comentários de código novo.

---

## 1. O problema, de novo

Pilotos de parapente e paramotor em voo precisam falar entre si e com quem faz o resgate em terra — o motorista que busca o piloto onde ele pousou. E a conversa do voo precisa ficar gravada.

O piloto em voo está com **as duas mãos nos batoques**. Com rádio comum, acionar o PTT e falar é difícil, e a qualidade do áudio é ruim. O app existe para que seja **fácil mandar uma mensagem**, para que as mensagens dos outros **toquem sozinhas**, e para que qualquer mensagem possa ser **ouvida de novo** na tela.

A diferença para tudo que veio antes: **o caminho é só a internet.** A ponte de rádio VHF sai do escopo.

### 1.1 O que mudou desde a última spec

A premissa da spec de 12/09 era a oposta: *"nos locais de voo raramente há cobertura de dados"*, e o rádio entrava como rede que funciona sem infraestrutura. Agora a aposta é que a cobertura de dados existe o suficiente, e a ponte de rádio deixa de pagar o seu custo — firmware, BLE, dedup entre antenas, a gaveta de três estados.

**Isso é aposta, não fato medido.** A conexão de um piloto em voo é intermitente: em altitude o celular vê muitas torres fracas ao mesmo tempo, e o satélite direto no celular, onde existe, ainda é restrito e lento. O desenho não depende de a rede ser boa; ele depende de a rede **voltar**. Por isso tudo o que a Fase 2 construiu para rede ruim — prazos, entrega atrasada, catch-up, fresco na frente — continua e fica mais importante, não menos.

### 1.2 Quem usa

| Quem | Onde | O que precisa |
|---|---|---|
| **Piloto em voo** | no ar, celular no bolso, mãos ocupadas, tela apagada | falar sem tirar a mão do batoque; ouvir sem olhar a tela |
| **Resgate** | em terra, no carro, rede melhor | ouvir e responder; saber onde e quando o piloto disse algo |
| **Todos, depois** | em casa | reouvir o voo inteiro |

Todos são membros da mesma sala. Não há papel diferente para o resgate nesta spec (§9).

---

## 2. Objetivos, não-objetivos, anti-objetivos

**Objetivos**

1. Mandar mensagem com o celular no bolso e a tela apagada, pelo gesto no fone — nas duas plataformas.
2. Tocar automaticamente o que os outros dizem, com o celular no bolso e a tela apagada — nas duas plataformas.
3. Cada participante termina o voo com **a conversa inteira** no próprio celular, inclusive o que foi dito enquanto ele estava sem sinal por alguns minutos.
4. Áudio leve: ~10× menor que hoje, porque a rede em voo é ruim.
5. **VOX** — falar e o app enviar sozinho. É o objetivo que mais aproxima o app do problema do §1, e é **o último a ser feito**, com desenho próprio (§8). Um VOX qualquer não serve.

**Não-objetivos, por enquanto**

- Rádio VHF, ESP32, BLE (§7).
- Lojas: o app não vai para a Google Play nem para a App Store (§6).
- Conta paga da Apple (§6).
- Histórico no servidor: o servidor guarda áudio por minutos, nunca vira arquivo (§4).
- Papel distinto para o resgate, posição/GPS, mapa.

**Anti-objetivos** — coisas que fariam o app fracassar mesmo funcionando:

- Uma fila que só cresce e toca fala velha. Fala vencida não toca, sem exceção (Fase 2, §2.1). Continua valendo.
- O piloto achar que foi ouvido quando não foi. Microfone que caiu sem aviso, mensagem não entregue sem aviso, captura que devolve silêncio sem erro — todos precisam aparecer na tela e por som.
- Um histórico com buraco que ninguém vê.

---

## 3. Áudio: AAC-LC

### 3.1 A decisão

**AAC-LC, 16 kHz, mono, em ADTS** (arquivo `.aac` cru), taxa de bits vinda do servidor, começando em **24 kbps**.

| | Segmento de 5 s | Banda de voz |
|---|---|---|
| Hoje: WAV PCM 16 kHz | 160 KB | 8 kHz |
| **AAC-LC 24 kbps** | ~17 KB | ~7 kHz |
| AAC-LC 16 kbps | ~11,5 KB | ~4,7 kHz (voz de telefone) |

Números medidos com o encoder da Apple no macOS e com fala sintética, não em aparelho nem com vento — §11.

### 3.2 Por que não Opus

Opus é melhor: em 12 kbps ele soa como AAC em 24, com metade do tamanho. Ficou de fora pelo **empacotamento**, não pelo codec:

- o Android só tem encoder Opus a partir do Android 10, e o app suporta desde o 7;
- o iPhone não toca Ogg Opus de forma confiável, e não há contêiner que toque nativamente nos dois sistemas nas versões suportadas;
- o pacote Flutter com libopus publicado quebra no iOS com Swift Package Manager no Flutter 3.47, e a correção depende de ferramenta de build declarada experimental, mantida por uma pessoa.

AAC-LC é codificado e tocado nativamente pelos dois sistemas desde as versões mais antigas que o app suporta. Nenhuma biblioteca nativa nova entra no app.

**Opus fica como saída** se o tamanho virar o gargalo. O campo `format` da mensagem é o que torna essa troca barata depois: o servidor trata áudio como bytes opacos.

### 3.3 Por que ADTS e não M4A

ADTS custa 7 bytes por quadro de 1024 amostras (~560 B num segmento de 5 s). M4A custa ~1 KB a mais por segmento, só se escreve inteiro no fim, e não emenda. ADTS emenda: quadros concatenados formam um stream válido.

### 3.4 Um encoder por fala, segmentos cortados em quadro

A regra "o segmento de 5 s corta o metadado, nunca o áudio" passa a valer também para o codec.

- **Um encoder contínuo por fala** (um `burst_id`). Um encoder novo por segmento insere ~130 ms de silêncio de *priming* no começo de cada um — um buraco audível a cada 5 s.
- **O segmento fecha em fronteira de quadro.** 5 s não é múltiplo de 1024 amostras; o segmento fecha a cada **78 quadros** (4,992 s), o maior múltiplo que cabe em `segment_max_ms`. Decisão de engenharia; o builder ajusta se `segment_max_ms` mudar.
- **Quem recebe toca os segmentos da mesma fala como uma coisa só** — concatenando os ADTS antes de tocar, ou alimentando o player em sequência sem reiniciar o decoder. Tocar cada segmento como fonte separada reinicia o decoder e pode estalar na emenda.

### 3.5 PCM continua sendo a captura

A captura continua PCM 16 kHz em stream. O AAC é uma cópia codificada a partir dele, **por código nativo nosso** (MediaCodec no Android, AudioConverter no iOS), via platform channel. O pacote `record` não entrega PCM e AAC da mesma captura, e duas capturas simultâneas não são confiáveis.

O PCM continua necessário, por três motivos novos — o antigo (derivar ADPCM para o rádio) morreu:

- detectar microfone que devolve silêncio sem erro (Android, §5.2);
- o microfone aberto durante o voo no iPhone decide o que vira mensagem a partir do stream (§5.1);
- o VOX, no fim, analisa o PCM cru.

### 3.6 Transição

**Hoje não há transição.** O app está em teste, nos aparelhos de bancada e de quem testa com o dono do projeto; todos são atualizados juntos. O app novo já sai mandando AAC, sem chave no servidor e sem convivência com APK antigo — um APK antigo que receba AAC fica mudo, e isso é aceito enquanto o app estiver em teste.

O que continua obrigatório: o app novo **toca os dois formatos**, porque o histórico gravado até aqui é WAV e continua tocando para sempre. O servidor segue aceitando os dois `format`, porque ele já trata áudio como bytes opacos e não custa nada.

**Quando o app for distribuído**, qualquer mudança de formato precisa de suporte a versão antiga — quem manda o quê, e quem consegue tocar o quê. Fica registrado para não ser descoberto com usuário de verdade ouvindo silêncio.

---

## 4. Servidor: 30 minutos, ou até todos terem

### 4.1 A decisão

O áudio fica no servidor **até 30 minutos, ou até todos os destinatários terem guardado**, o que vier primeiro. O histórico continua 100% no celular de cada um; o servidor continua sendo transporte, não arquivo. O que muda é quanto tempo dura o transporte.

### 4.2 Por quê

O objetivo 3 do §2: cada um termina o voo com a conversa inteira. Hoje um piloto que fica 3 minutos sem sinal perde para sempre o que foi dito nesse intervalo — o catch-up olha 60 s para trás e o áudio vive 5 min no servidor.

Isto **não** muda o que toca. A janela maior serve ao histórico: fala vencida chega, entra no histórico marcada como atrasada, e não toca, como sempre.

### 4.3 Orçamentos novos

| Config | Antes | Agora | Por quê |
|---|---|---|---|
| `blob_ttl_ms` | 5 min | **30 min** | teto de vida do áudio no servidor |
| `catchup_window_ms` | 60 s | **30 min** | quem volta do silêncio completa o histórico |
| `delivery_deadline_ms` | 5 min | **30 min** | quem ficou sem sinal ainda entrega o que disse; a fila de saída continua em memória e morre com o processo |
| `playback_deadline_ms` | 30 s | 30 s | não muda |

Os três valores de 30 min são decisão de engenharia a partir do "talvez 30 minutos" do dono do projeto, e ficam no `GET /config` como todos os outros para serem calibrados em campo.

`delivery_deadline_ms` subir junto é consequência, não acréscimo: com ele em 5 min, quem ficou 10 min sem sinal teria a própria fala virando **não entregue** enquanto o servidor ainda segura o áudio dos outros por 30. O piloto receberia o voo inteiro e o grupo não receberia o dele.

### 4.4 "Até todos terem guardado"

Contrato novo:

```
POST /messages/{message}/received      → 204
```

O app chama **depois de gravar o áudio no histórico local**, não depois de baixar. Download que cai no meio não pode contar como entregue.

**Destinatários** de uma mensagem são os membros **atuais** da sala, menos o autor. Quem sai deixa de ser esperado. Quem entra enquanto a mensagem ainda está no servidor passa a ser esperado também.

**Quem entra recebe a conversa dos últimos 30 minutos.** Decisão de uso: o resgate que entra na sala com o voo em andamento precisa saber o que já foi dito. Isto revoga, para essa janela, a regra da spec de 12/09 (§6.3) de que "quem não estava na sala naquele voo nunca vê aquelas mensagens" — vale agora para o que é mais velho que 30 min. O catch-up e o download não filtram por `joined_at`, como hoje.

O limite, aceito: o apagamento antecipado não espera quem ainda não entrou. Se todos os membros atuais já guardaram uma mensagem, ela sai do servidor, e quem entrar depois não a recebe. A conversa recente que todos já ouviram é a que se perde para o recém-chegado; a que ainda está circulando chega.

Quando todos os destinatários confirmaram, o servidor **apaga o blob** sem esperar o `expires_at`, e marca a linha como purgada (`purged_at`). A linha fica até o `expires_at`, e só então sai, como hoje. O teto de 30 min continua sendo o que apaga a mensagem de quem nem abriu o app naquele dia. Sala sem nenhum outro destinatário purga na hora.

**Por que a linha fica:** é ela que torna o upload idempotente (Fase 2, §6.2.1). O autor que perdeu a resposta do upload em rede ruim e reenvia depois que todos já confirmaram precisa receber a mensagem que já existe, com o `created_at` original — não recriar a mensagem, republicar o evento e ganhar um `created_at` novo que o faria se ver como "entregue atrasada". Uma linha purgada **não aparece** no catch-up, e o download dela responde 410.

Modelo: tabela `message_receipts` (`message_id`, `user_id`, `received_at`), única por par, e coluna `purged_at` em `messages`. Confirmação repetida é idempotente.

Esta seção revisa "blob e linha apagados juntos" da Fase 2 (§6.1) e do `CLAUDE.md` do servidor: continuam juntos no `expires_at`; antes dele, só o blob pode sair.

### 4.5 Catch-up maior

Com janela de 30 min, o limite de `catchup.max_messages` (200 segmentos, ~16 min de fala) pode ser atingido. O app já consegue paginar — pede de novo com `since` = `created_at` da última recebida —, mas hoje não pede. O app **tem que** repetir enquanto a resposta vier cheia. Com AAC, 30 min de conversa intensa são ~1 a 2 MB.

---

## 5. Em voo de verdade: o segundo plano nas duas plataformas

O que era Fase 4 vira requisito central. Sem isso, o piloto precisa tirar o celular do bolso, e o app não resolve o problema do §1.

### 5.1 iPhone: microfone aberto durante o voo

O iOS proíbe **começar** a gravar com o app em segundo plano, mas deixa **continuar** uma gravação que começou com o app aberto. É por isso que o gesto do fone com a tela bloqueada não abre o microfone hoje.

**A captura liga em "Entrar em voo", com o app aberto, e não para até "Sair do voo".** O gesto do fone deixa de ligar o microfone: ele decide quais amostras do stream viram mensagem e quais são descartadas. O sistema nunca vê um "começar a gravar" em segundo plano.

Condições, todas obrigatórias:

- o engine de captura **nunca** é pausado nem parado durante o voo — o descarte é no nosso código;
- a sessão de áudio é ativada **só em primeiro plano**; a gestão automática de sessão do `record` e do `just_audio` fica desligada depois da ativação, porque os dois ativam e desativam a sessão por conta própria;
- o `record` fica **fixado na versão atual** (7.1.1, com `record_ios` 2.1.1). O `^7.1.1` do `pubspec.yaml` aceita a 7.2.0, que reescreve a implementação do iOS inteira.

**O preço, aceito:**

- a bolinha laranja de microfone fica acesa o voo inteiro;
- bateria — não medida (§11);
- a voz é captada pelo **microfone do iPhone**, não do fone. Usar o microfone do fone (HFP) faz o iOS parar de entregar os gestos do fone ao app. O gesto é o PTT; ele vence;
- **ligação, Siri ou outro app derrubam o microfone**, e retomar é "começar a gravar" — proibido em segundo plano. O app precisa detectar a queda e avisar o piloto por som, porque ele vai ter que abrir o app para religar.

O silêncio em laço que hoje mantém a sessão viva pode ficar desnecessário com o microfone aberto. Sai só depois de o teste de duas horas no bolso dizer que pode (§11).

**Alternativa recusada: o framework PushToTalk da Apple.** É o caminho oficial e resolveria a tela bloqueada, mas exige push da Apple (APNs), que exige conta paga (§6). Fica registrado como evolução se a conta paga voltar.

### 5.2 Android: um serviço em primeiro plano que nasce no "Entrar em voo"

O app já tem um Foreground Service: o do `audio_service`, tipo `mediaPlayback`, configurado para não cair na pausa (`androidStopForegroundOnPause: false`, em `lib/main.dart`). É ele que recebe o gesto do fone, e o gesto já chega com a tela bloqueada no Android. O que **não está verificado** é se o conjunto — escuta, reprodução automática e WebSocket — sobrevive com a tela apagada por horas: a aceitação da Fase 2 registrou que a escuta em segundo plano no Android nunca foi testada. A Fase B começa medindo isso (§11, testes 9–11) antes de mexer.

- **Um serviço próprio**, tipo `microphone`, sobe em "Entrar em voo" com o app visível e só desce em "Sair do voo". Nunca é reiniciado a partir do segundo plano. Desde o Android 14, o tipo `microphone` só pode ser criado com o app visível, e um serviço criado em segundo plano não tem acesso ao microfone. O serviço do `audio_service` continua como está, com o gesto e a reprodução; se o diagnóstico mostrar que ele cai, a correção entra aqui.
- **O mesmo modelo do iPhone**: a captura liga em "Entrar em voo" e o gesto decide o que vira mensagem. O Android permitiria começar a gravar dentro do serviço, mas um modelo só nas duas plataformas é menos código e menos teste. Decisão de engenharia; revista se a bateria medida for ruim.
- **Detectar silêncio:** sem o serviço certo, a captura no Android devolve PCM zerado **sem erro**. O app verifica o pico do PCM e avisa.
- **Bateria e fabricantes:** sem loja, o app pode pedir direto a isenção de otimização de bateria e segurar um wake lock parcial durante o voo. Ele também guia o piloto até as telas de "início automático" de fabricantes agressivos (Xiaomi e Huawei são os piores casos).

### 5.3 Dentro e fora do voo

"Entrar em voo" é o modo de quem está **na operação** — piloto no ar e resgate no carro. Os dois querem a mesma coisa: celular guardado, mensagens tocando sozinhas, falar pelo fone. O resgate entra em voo também, e paga o mesmo preço (indicador de microfone, bateria); o nome do botão pode mudar, a função não. Um modo "só escuta", sem microfone aberto, fica em aberto (§13).

**Fora do voo** — em casa, na bancada, revendo o histórico — o app funciona como hoje: o PTT da tela abre o microfone a cada toque, o que é permitido porque o app está na frente. São dois ciclos de vida da captura (aberta o voo inteiro × aberta por toque) e **uma** lógica de decidir o que vira mensagem.

### 5.4 O gesto do fone

Continua sendo liga/desliga — o comando de mídia é discreto, não existe "segurar" nas duas plataformas.

O teto da fala pelo gesto hoje é o `segment_max_ms`: **a fala pelo fone corta em 5 s**. Ele passa a ter config própria:

| Config | Padrão | Significado |
|---|---|---|
| `gesture_talk_max_ms` | 30 s | teto de uma fala aberta pelo gesto; a rede de proteção para o segundo toque que não chega |

30 s é chute, a calibrar com os pilotos.

### 5.5 Interrupções e quedas — o anti-objetivo do §2

Todo estado em que o piloto acha que está transmitindo ou ouvindo e não está precisa de aviso **por som**, porque a tela está no bolso:

- microfone derrubado por ligação ou Siri (iPhone);
- captura devolvendo silêncio (Android);
- conexão com o servidor caída há mais de alguns segundos;
- mensagem que virou **não entregue**.

Os sons de aviso já existem para PTT (`cues.dart`). O desenho exato de cada aviso fica para o builder.

---

## 6. Sem lojas, sem conta paga da Apple

Restrições de projeto, por decisão do dono, por enquanto.

**Android:** distribuído por APK direto, como hoje (release por tag no GitHub). As políticas do Google Play deixam de pesar: declarações de tipo de Foreground Service, aviso de wake lock longo na ficha do app, restrição a pedir isenção de bateria. O app pode fazer as três coisas.

**iPhone:** **só o dono do projeto usa**, instalando direto pelo Mac. O produto, para o grupo, é Android. O iPhone é plataforma de desenvolvimento e de uso pessoal; o trabalho de §5.1 continua necessário porque ele voa com ele.

O que muda quando a anuidade da Apple vencer (hoje paga; perfis no Mac valem até set/2027, data da conta não confirmada):

- a instalação passa a expirar em **7 dias** — depois disso o app não abre até ser reinstalado pelo Mac;
- push (APNs) fica indisponível — o que já tira o PushToTalk do caminho (§5.1);
- `UIBackgroundModes: audio` é chave do Info.plist, não capability paga — deve continuar funcionando, mas **não testado** com conta gratuita (§11).

Reinstalar por cima pelo `xcrun devicectl` preserva o histórico. `flutter install` desinstala antes e apaga.

**Consequência para a §8 da spec de 12/09 e para a §7.1 da Fase 2:** a preocupação com revisão da App Store (gravação em segundo plano, silêncio em laço) deixa de existir enquanto esta restrição valer.

---

## 7. O que é arquivado

**Arquivado** quer dizer: fora de escopo, sem trabalho nenhum, mantido no repositório como histórico de decisão. Volta se o rádio voltar.

- [2026-09-16-fase-1-ponte-ble-design.md](2026-09-16-fase-1-ponte-ble-design.md) e o plano dela — inteiras.
- [2026-09-17-radio-first-design.md](2026-09-17-radio-first-design.md) — inteira.
- O firmware do ESP32 (Marcos 1–6).
- Da spec de 12/09: §3, §4, os módulos `ble/` e `bridge/` da §5.1, a recepção ao vivo da §5.4, o botão no ESP32 da §5.6.

**Fica no contrato, sem uso:** `origin: radio`, `radio_relay_deadline_ms` e `frequency_hz` com as faixas do `GET /config`. Remover não traz ganho e obrigaria migração; voltam a servir se o rádio voltar. A **frequência sai da tela** do app — mostrar um campo de rádio num app sem rádio confunde.

---

## 8. VOX — por último, e não agora

O VOX é o objetivo que mais aproxima o app do problema: falar e pronto, sem gesto nenhum. Sem rádio, o motivo que o adiava na spec de 17/09 — disparo falso ocupando o canal VHF de emergência — deixa de existir; um disparo falso agora custa uma mensagem com ruído na sala.

Mesmo assim, ele vem **depois de tudo o mais estar certo**, com desenho próprio. Um VOX ruim — que dispara com vento, corta a primeira sílaba, ou não dispara quando o piloto fala — é pior que o gesto. Nada nesta spec é desenhado em função dele. O que ele vai encontrar pronto, como efeito colateral de decisões tomadas por outros motivos, é a captura PCM contínua durante o voo (§5.1–5.2).

---

## 9. Faseamento

**Fase A — Áudio leve e registro completo.** AAC-LC (§3), os orçamentos de 30 min (§4.3), `POST /messages/{message}/received` e o apagamento antecipado (§4.4), catch-up paginado (§4.5), `gesture_talk_max_ms` (§5.4), frequência fora da tela (§7). Servidor e app. Testável em bancada.

**Fase B — Em voo de verdade.** O microfone aberto e o serviço em primeiro plano (§5.1–5.2), os avisos por som (§5.5). Absorve as pendências de aceitação da Fase 2: critério 3 (modo avião por 20 s), critério 4b (offline além do prazo de entrega, agora 30 min) e o teste de uma hora no bolso. Só se aceita em voo, não em bancada.

**Fase C — VOX.** Spec própria.

---

## 10. O que esta spec revisa

**Na spec de 12/09:** §1 e §1.1 (o problema e os participantes) → §1 desta; §2, decisões "uma ponte ativa", "dedup por janela" e "dois níveis de qualidade" → arquivadas; "sala em servidor central" e "mensagem de no máximo 5 s" continuam; §3 e §4 → arquivadas; §5.1 → sem `ble/` e `bridge/`, com `background/` na Fase B; §5.2 → o PCM deriva AAC, não ADPCM; §5.5 → vira a Fase B; §5.6 → o gesto do fone é o acionamento, o botão do ESP32 é arquivado; §5.7 → `flutter_blue_plus` sai; §6.3 → §4 desta, incluindo "quem não estava na sala nunca vê", que passa a valer só além de 30 min (§4.4); §7 → §9 desta; §8 → §11 desta; §9, codec → resolvido (§3).

**Na spec da Fase 2:** §2, tabela de orçamentos → §4.3 desta, mais `gesture_talk_max_ms` e `audio_bitrate_bps` (§12); §2.1, "o buffer de TTL curto encolhe para minutos" e "o storage passa a cobrir engasgo de reconexão, não ausência" → revogados: o storage passa a cobrir ausência de até 30 min, para o histórico, não para tocar; §2.1, "sem internet… nada sobe retroativamente" → já contradito pela própria entrega atrasada, agora revogado; §5.1, formato → AAC-LC (§3); §6.1 → mais `message_receipts`; §6.2 → mais `POST /messages/{message}/received`; §6.2.1, `format` → mais o valor da §12; §7.1 → substituída pela §5.1 desta, sem o adendo de App Store.

**A spec de 17/09** é arquivada inteira, e com ela a pergunta aberta sobre `playback_deadline_ms` diferente para quem está em terra — que continua real e passa para a §13 desta.

---

## 11. Riscos e testes em aparelho

Tudo em §3 e §5 vem de documentação, fórum de engenheiros da Apple e do Google, e código-fonte de pacotes — **não de teste**. Cada item abaixo pode mudar uma decisão.

**Áudio (Fase A)**

1. Qual encoder AAC o `MediaCodecList` entrega no Samsung de bancada, e se ele respeita 24 kbps (o encoder do AOSP troca o bitrate sozinho e só avisa no logcat).
2. AAC gravado no Android tocando no iPhone e vice-versa, pelo `just_audio`, com extensão `.aac`.
3. Estalo na emenda entre segmentos da mesma fala; silêncio de *priming* no começo de cada fala.
4. **Teste de escuta com os pilotos**: 16, 20 e 24 kbps, com vento real gravado em voo. Vento consome bits, e a fala sintética da medição não mostra isso.

**Segundo plano (Fase B)**

5. iPhone: captura contínua por mais de 2 h com a tela bloqueada, sem o silêncio em laço — o processo sobrevive? quanto de bateria?
6. iPhone: qualidade do microfone do iPhone no bolso, com vento.
7. iPhone: ligação e Siri durante o voo — o microfone volta? o aviso toca?
8. iPhone: gesto de "silenciar" dos AirPods (iOS 17+) chega ao app com a tela bloqueada? Se chegar, resolve o dilema microfone-do-fone × botões (§13).
9. Android: gravar pelo gesto com a tela apagada por mais de 30 min, nos Android disponíveis; o PCM não sai zerado?
10. Android: reprodução automática com a tela apagada, sem o serviço cair.
11. Android: o WebSocket sobrevive ao Doze com o serviço de pé, com e sem wake lock?
12. Android: Xiaomi e Samsung com configuração padrão, por 2 h.

**Rede (Fase B, em voo)**

13. Quanto tempo o celular fica conectado durante um voo real. É a medida que confirma ou derruba a aposta do §1.1.

---

## 12. Contrato — resumo

**`GET /config`** passa a devolver, dentro do objeto `budgets` e ao lado dos orçamentos que já estão lá:

| Campo | Padrão | Significado |
|---|---|---|
| `gesture_talk_max_ms` | 30000 | teto da fala aberta pelo gesto (§5.4) |
| `audio_bitrate_bps` | 24000 | taxa de bits do AAC-LC; o app arredonda para o valor mais próximo que o encoder da plataforma aceita (§3.1) |

e com padrões novos `blob_ttl_ms`, `catchup_window_ms` e `delivery_deadline_ms` (§4.3).

**`POST /rooms/{id}/messages`:** `format` aceita `aac-lc-adts-16k` além de `wav-pcm16-16k`. `captured_at` continua obrigatório e validado contra o novo `delivery_deadline_ms`.

**`POST /messages/{message}/received`:** novo, §4.4. Só membro da sala; idempotente; 204.

**`GET /messages/{id}/audio`:** responde 410 para mensagem purgada (§4.4). O catch-up não devolve mensagem purgada.

**Sem mudança:** eventos (`message.new`, `room.updated`), presença, identidade, catch-up (a não ser a janela e a exclusão de purgadas), salas.

---

## 13. Questões em aberto

- **`playback_deadline_ms` para o resgate.** Uma fala de 90 s ainda é útil para quem está dirigindo atrás do piloto, e é ruído para quem está voando. Decisão de uso, para os pilotos.
- **Microfone do fone × botões do fone, no iPhone.** Hoje o gesto vence e a voz sai pelo microfone do iPhone, no bolso. Se o teste 6 mostrar que isso não serve, as saídas são o gesto dos AirPods (teste 8) ou trocar de perfil Bluetooth durante a fala.
- **Modo "só escuta"** para o resgate: ouvir com a tela apagada sem manter o microfone aberto. Hoje quem está na operação entra em voo e paga o preço inteiro (§5.3).
- **Teto de upload** (`upload.max_size_kb`): pode baixar de 512 KB agora que nenhum aparelho manda WAV (§3.6); fica para o builder escolher o valor.
- **Avisos por som** (§5.5): quais sons, e se a queda de conexão avisa sempre ou só depois de um tempo.
