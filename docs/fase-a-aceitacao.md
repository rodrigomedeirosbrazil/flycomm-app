# Fase A — aceitação (§9 e §11 da spec de 03/12)

Spec: `docs/specs/2026-12-03-so-internet-design.md` · Plano:
`docs/superpowers/plans/2026-12-03-fase-a-app.md`

Este documento registra só o que foi **medido em aparelho**. Seção sem resultado
está marcada **pendente**, e nenhum número aqui foi inventado: o código de cada
tarefa foi escrito e compilado sem aparelho à mão, e a checagem no aparelho
ficou para quem o tiver.

---

## Task 9 — Encoder AAC no Android (MediaCodec) — **pendente**

Estado do código: `AacEncoderChannel.kt` implementa `start`, `encode` e `finish`
do canal `flycomm/aac`, registrado em `MainActivity.configureFlutterEngine`.
`flutter build apk --debug` compila. Nada disso foi executado em Android.

Aparelho: Samsung de bancada.

Build e instalação como em `instalar-nos-aparelhos` (memória do projeto):
`flutter build apk --release` com os quatro `--dart-define` e `--build-number`
acima do instalado, `adb install -r`. Instalar com `-r` preserva o histórico.

Na sala, falar ~12 s pelo PTT da tela. Conferir:

- [ ] **Encoder escolhido e taxa (§11, teste 1).** `adb logcat | grep -i "aac\|Requested bitrate"`
  mostra o nome do encoder (linha `FlycommAac: AAC encoder: <nome>, requested bit rate 24000 bps`),
  a faixa de taxas que ele aceita, e **nenhum** `Requested bitrate ... unsupported`.
  Anotar o nome do encoder.
- [ ] **Três mensagens no histórico**, e no servidor `format = aac-lc-adts-16k` com
  `size_bytes` na casa de 15 KB nas duas primeiras (segmentos cheios de 78 quadros, 4992 ms).
- [ ] **Reprodução pelo histórico no próprio aparelho**: voz inteligível, sem buraco
  entre os segmentos (§11, teste 3: estalo na emenda e silêncio de *priming* no começo da fala).
- [ ] **Segunda fala logo depois** abre um encoder novo sem erro no logcat (uma sessão
  por `burst_id`, `start` com sessão aberta fecha a anterior).

| Medida | Resultado |
|---|---|
| Nome do encoder (`codec.name`) | **pendente** |
| Taxa pedida / respeitada | **pendente** |
| `size_bytes` dos segmentos 0 e 1 | **pendente** |
| Voz inteligível, sem buraco na emenda | **pendente** |
