# Design: Sala pela frequência — entrar na rampa como no rádio

Revisa a §3 (Sala) e a tabela de endpoints da §6.2 de [2026-09-13-fase-2-sala-e-backend-design.md](2026-09-13-fase-2-sala-e-backend-design.md), nos pontos da §3 desta spec. Convive com [2026-12-03-so-internet-design.md](2026-12-03-so-internet-design.md), que continua sendo a direção geral.

Convenção, a mesma da spec só-internet: a prosa é em português; **todo artefato de desenvolvimento é em inglês** — identificadores, nomes de campo, mensagens de log e comentários de código novo.

---

## 1. O problema

Na rampa, antes de decolar, a pergunta é "em qual sala eu entro?". No rádio ela já tem resposta: **a frequência**. Todo mundo sabe de cabeça em qual está, e digita seis números.

O código de convite (`FLY-7K2M`) responde à mesma pergunta de outro jeito, pior para o uso: alguém precisa ter o código, passá-lo adiante, e quem o recebe digita letras e números sem hábito nenhum. A frequência o piloto já tem na cabeça.

Esta spec faz a sala ser **achada pela frequência**. É um protótipo: nada de localização, presença online nem opção de esconder a sala. Isso fica para a refatoração, se o uso crescer (§4).

---

## 2. Decisões

**D1. Frequência são 6 dígitos em kHz.** `148180` é 148,180 MHz e vira `frequency_hz = 148180000`. Ela passa a ser **obrigatória para criar a sala**. Pode ser trocada, mas não limpa. O piloto digita como escreve (`148.180`, `148 180`), e o app guarda só os dígitos. A razão: é como a frequência é dita e lida no rádio, e inteiro em Hz continua sem carregar erro de ponto flutuante. Canais de 12,5 kHz (148,1875 MHz) ficam de fora, porque não cabem em 6 dígitos de kHz — foi aceito.

**D2. Nome opcional.** A frequência identifica a sala, o nome só a distingue de outra na mesma frequência. Sem nome, o app mostra a frequência formatada (`148.180`).

**D3. Busca pela frequência.** `GET /rooms/search?frequency_hz=148180000` devolve, em `data`, as salas daquela frequência que têm **pelo menos 1 membro**, ordenadas por `updated_at` decrescente, no máximo 20. Sala em que todo mundo saiu mantém a frequência, mas não aparece. "Ativa" é a ordem, não um filtro: criar, entrar, renomear e mandar mensagem atualizam o `updated_at`. A razão para ordenar em vez de filtrar: não existe presença online, e inventar um corte de tempo seria uma regra a mais para explicar na rampa.

**D4. Entrada pelo id.** `POST /rooms/{room}/join`, idempotente, para quem ainda não é membro. Quem já é membro e entra de novo não falha nem duplica: o servidor responde como se tivesse entrado, e o app só abre a sala. A razão: o id sai da busca, então não há segredo a conferir, e o piloto toca em "entrar" sem saber se já estava lá.

**D5. Código de convite fica intocado no servidor.** Coluna, geração e `POST /rooms/join` continuam como estão. O app para de mostrá-lo. A remoção fica para a refatoração, porque apagar agora é migration e superfície de teste sem ganho para o piloto.

**D6. A lista de escolha.** Quando há mais de uma sala na frequência, o piloto escolhe por **quem está dentro**: o nome da sala (ou a frequência, sem nome), até 3 `display_name` e "e mais N". Com uma sala só, o app entra direto nela.

---

## 3. O que isto revisa na spec da Fase 2

- **§3, "A frequência é informativa":** deixa de ser só informativa. O sistema continua sem verificar se algum rádio está mesmo ali, mas a frequência agora é o que **identifica e localiza** a sala. Segue como inteiro em Hz, validada nas faixas configuráveis (136–174 MHz e 400–470 MHz).
- **§3, "É opcional":** passa a ser **obrigatória na criação**. No banco continua nullable, por causa das salas criadas antes. Nunca float.
- **§3, "Entrada por código curto":** sai da interface do app. O código existe no servidor (D5), mas a entrada é pela frequência.
- **§3, "Nome, frequência e um código de convite":** o nome passa a ser opcional (D2).
- **§6.2, tabela da API:** ganha duas rotas.

```
GET    /rooms/search?frequency_hz=...   salas daquela frequência com membro (D3)
POST   /rooms/{room}/join               entra pelo id, idempotente (D4)
```

Ambas exigem token Sanctum, como o resto. `POST /rooms` passa a exigir `frequency_hz`, e `name` fica opcional; `PATCH /rooms/{id}` aceita trocar a frequência, mas não limpá-la. A sala segue **plana**: qualquer membro renomeia e muda a frequência, e todo vínculo é `role = member`.

---

## 4. Fora de escopo, para a refatoração

- Localização: achar salas por proximidade.
- Presença online: saber quem está de fato conectado agora.
- Sala escondida da busca.
- Canais de 12,5 kHz (frequências com casa decimal abaixo de 1 kHz).
- Remoção do código de convite (coluna, geração e `POST /rooms/join`).
