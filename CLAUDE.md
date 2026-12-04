# flycomm-app

App Flutter da sala de pilotos. Leia
[docs/specs/2026-12-03-so-internet-design.md](docs/specs/2026-12-03-so-internet-design.md)
antes de qualquer coisa — é a direção atual, e revisa partes das anteriores.
Depois leia
[docs/specs/2026-12-03-sala-pela-frequencia-design.md](docs/specs/2026-12-03-sala-pela-frequencia-design.md),
que faz a sala ser achada pela frequência e revisa a §3 da Fase 2, e
[docs/specs/2026-09-13-fase-2-sala-e-backend-design.md](docs/specs/2026-09-13-fase-2-sala-e-backend-design.md),
que define o escopo e o contrato da sala.

## As specs são espelho, não original

`docs/specs/` são cópias verbatim de `flycomm/docs/superpowers/specs/`.
**Nunca edite esses arquivos aqui.** Mudança de contrato (endpoint, payload de
evento, nome de campo, orçamento de tempo) é commit no `flycomm` e depois `cp`
para os dois repos.

Se durante a implementação você concluir que o contrato da spec está errado,
**pare e avise**, não ajuste localmente nem contorne no cliente.

## Invariantes que é fácil violar sem perceber

- **Uma voz por vez.** A fila de reprodução é FIFO estrito, nunca sobreposta.
  Enquanto o PTT está acionado, nada toca (meio-duplex).
- **Áudio tem prazo.** Item cuja **fala** é mais velha que `playback_deadline`
  sai da fila **sem tocar** e vira "atrasada" no histórico — ouvível por toque,
  nunca automaticamente. Uma fila que só cresce é bug, não backlog.
- **Dois relógios, duas perguntas.** `created_at` é do servidor e responde
  "quando isto chegou": é o `since` do catch-up. `captured_at` responde "quando
  isto foi dito": é a idade da fala, e é só ela que decide se toca. Com entrega
  atrasada permitida (§2.1 da spec), `created_at` mede o tempo errado — uma fala
  de três minutos atrás recebida agora tem `created_at` de agora.
- **Frescor é contra o relógio do servidor.** Calcule o desvio a partir da
  resposta HTTP e aplique — inclusive ao carimbar `captured_at` na gravação.
  Nunca compare nem carimbe com o relógio local direto.
- **Os orçamentos vêm de `GET /config`**, não de constantes no código. Isso
  inclui `gesture_talk_max_ms` (teto da fala pelo gesto do fone) e
  `audio_bitrate_bps` (taxa do AAC).
- **A mensagem sobe mesmo vencida, e não toca.** O upload insiste até
  `delivery_deadline`, contado da captura. Entregue depois do prazo, ela entra
  no histórico dos outros marcada como **atrasada**, encaixada onde foi
  **gravada**, e vira **entregue atrasada** para quem falou. Passado o teto,
  **não entregue** — e aí não existe mais fila: a de saída vive em memória, no
  escopo do app, e morre com o processo. Nos dois casos o piloto precisa ver,
  porque a informação é a mesma: ninguém te ouviu ao vivo.
- **Fresco na frente.** Segmento que ainda cabe no `playback_deadline` passa na
  frente do atrasado na fila de subida. O atrasado é trabalho de fundo: não
  segura a conversa do presente para registrar o passado.
- **Segmento de 5 s corta o metadado, nunca o áudio.** Ao fechar um segmento, a
  captura não para.
- **Grava PCM uma vez.** A captura é PCM 16 kHz em stream, e o AAC é uma cópia
  codificada a partir dele. Não grave direto em formato comprimido: o PCM
  continua necessário para detectar microfone mudo, para o microfone aberto em
  voo decidir o que vira mensagem, e para o VOX (§3.5 da spec de 03/12).
- **AAC por fala, não por segmento.** Um encoder por `burst_id`, nunca um novo a
  cada segmento. O segmento fecha em fronteira de quadro (78 quadros de 1024
  amostras com `segment_max_ms` de 5 s), então a captura e o encoder não param
  ao fechar.
- **Confirmar só depois de gravar.** `POST /messages/{id}/received` sai depois
  de o áudio estar no disco e o caminho no histórico, nunca depois de só baixar
  (§4.4 da spec de 03/12). Falha na confirmação não vira erro visível nem muda
  estado: o teto de 30 min do servidor cobre.
- **O histórico é 100% local e permanente.** O servidor é transporte, não
  arquivo: segura a mensagem até 30 min ou até todos os destinatários
  confirmarem. Não busque histórico antigo lá, ele não existe.

## Módulos

Da spec: `audio/`, `room/`, `history/`, `ui/`. Os módulos `ble/` e `bridge/`
estão arquivados junto com o rádio, e `background/` é da Fase B — não crie
diretórios vazios para eles.

## Dependência do backend

O app se desenvolve contra o `flycomm-server` rodando de verdade
(`docker compose up` com seed), não contra mocks.
