# Design: o app se atualiza pelo GitHub (Android)

## 0. Este documento não muda o contrato

Nada aqui fala com o `flycomm-server`. O app consulta a API pública do GitHub e
o instalador do Android. Por isso a spec mora neste repo, como a de
[configuração e usabilidade](2026-09-14-config-e-usabilidade-design.md), e não
no `flycomm`.

Se durante a implementação aparecer a vontade de o servidor dizer algo sobre
versão (versão mínima, por exemplo), **pare e avise**: aí é contrato, e passa
pelo `flycomm`. Esse caso foi discutido e adiado (§3, não-objetivos).

---

## 1. O problema

Hoje o APK chega ao piloto por um link para o release no GitHub. Para atualizar,
ele abre o navegador, baixa, acha o arquivo e instala. Isso a cada versão, e só
se alguém avisar que saiu uma.

O objetivo é que o próprio app perceba que existe versão nova, avise, e, se o
piloto aceitar, baixe e entregue o APK ao instalador do Android. Do lado do
piloto sobram dois toques: "Atualizar" no app e "Instalar" na tela do sistema.

---

## 2. O que já existe e esta feature reaproveita

- **Repositório público.** `GET https://api.github.com/repos/rodrigomedeirosbrazil/flycomm-app/releases/latest`
  responde sem token. O limite sem autenticação é de 60 chamadas por hora por
  IP, folgado para uma checagem por abertura do app. `releases/latest` já ignora
  rascunhos e pré-releases.
- **Versão derivável da tag.** O `release.yml` publica com tag `AAAA-MM-DD.N`,
  `versionName` = a tag e `versionCode` = `AAAAMMDDNN` (`2026-12-03.1` →
  `2026120301`). O app compara números, não datas nem strings.
- **Asset único.** Cada release tem um APK universal, `flycomm-<tag>.apk`
  (≈ 61 MB hoje), e a API devolve o campo `digest` (`sha256:…`) do asset.
- **Mesma chave de assinatura.** O CI recusa publicar APK que não esteja
  assinado com a chave de release. Isso é o que deixa o Android instalar **por
  cima**, preservando o histórico local.

---

## 3. Objetivos, não-objetivos, anti-objetivos

**Objetivos**

- O app sabe qual versão está instalada e qual é a mais nova publicada.
- Havendo versão nova, avisa o piloto, sem interromper nada.
- Se o piloto aceitar: baixa, confere a integridade e abre o instalador do
  Android.
- Só Android.

**Não-objetivos (decididos)**

- **Atualização obrigatória / versão mínima.** Atualizar é sempre escolha do
  piloto. Bloquear versão antiga exigiria o servidor informar uma versão
  mínima (contrato). Fica para quando o app for distribuído além do grupo de
  teste — ver §4.3 da [spec de 03/12](../../specs/2026-12-03-so-internet-design.md).
- **iOS.** Não há caminho equivalente sem loja. Em iOS a feature não aparece.
- **Instalação silenciosa.** O Android não permite a um app comum; a tela de
  confirmação do sistema sempre aparece.
- **Notas de versão.** O corpo do release hoje é texto para quem instala por
  `adb`, não para piloto. O aviso mostra só a versão.

**Anti-objetivos (seria fracasso mesmo funcionando)**

- **Perder mensagem por causa da atualização.** Instalar mata o processo, e a
  fila de saída vive em memória (CLAUDE.md, "A mensagem sobe mesmo vencida").
  Atualizar com mensagem esperando para subir é perder essa mensagem.
- **Atrapalhar a conversa.** Nada de diálogo dentro da sala, nada de download
  disputando banda com áudio sem o piloto ter pedido.
- **Apagar o histórico.** Nenhum caminho pode sugerir desinstalar.
- **Trocar o backend de um build de desenvolvimento.** O release do CI aponta
  para produção; um build local apontando para a LAN não pode se oferecer para
  "atualizar" para ele.

---

## 4. Abordagens consideradas

**A. Pacote `ota_update` (7.1.0).** Baixa, confere sha256 e instala, com
progresso. Descartada: última versão há ~12 meses, nada documentado sobre
Android 14–16, README desatualizado (ainda pede `WRITE_EXTERNAL_STORAGE`),
exige ligar desugaring no Gradle. Economiza pouco código e, quando falhar no
aparelho, falha num lugar que não enxergamos — e cada tentativa custa um build e
um teste manual.

**B. `dio` + canal nativo pequeno. (Escolhida.)** O download usa o `dio`, que já
é dependência e dá progresso. Um `MethodChannel` em Kotlin faz o que só o nativo
faz: ler o `versionCode` instalado, checar/pedir a permissão de instalar, e
entregar o APK ao instalador via `FileProvider` com `ACTION_VIEW`. É o mesmo
instalador do sistema que o navegador aciona hoje, ou seja, um caminho já
provado nos aparelhos. O custo é ter umas dezenas de linhas de Kotlin nossas.

**C. Só abrir o link do APK no navegador.** Descartada: mantém exatamente o
passo que a feature existe para tirar.

---

## 5. Comportamento

### 5.1 Quando checa

- **Ao abrir o app**, uma vez, em segundo plano, depois que a lista de salas
  aparece. Falha (sem rede, GitHub fora, limite de taxa) é **silenciosa**: não
  há aviso, tenta de novo na próxima abertura.
- **Pelo botão "Verificar atualização"** na tela de Configuração. Aqui a falha
  é **visível** ("Não deu para verificar: …"), e "já está na mais nova" também
  é dito.
- Não há checagem periódica com o app aberto. *(Minha decisão: o app passa
  horas aberto em voo; uma checagem por abertura basta e não gasta dado à toa.)*

### 5.2 Quem checa

Só o build do CI. O `release.yml` passa um `--dart-define` novo
(`FLYCOMM_UPDATES=github`); sem ele, a feature não existe — nem checagem, nem
botão. Isso cobre o anti-objetivo do build de desenvolvimento sem depender de
heurística sobre o número de versão (build local às vezes usa número alto de
propósito para instalar por cima; ver a trava de `versionCode`).

Em iOS a feature também não existe, independentemente do define.

### 5.3 O que é "versão nova"

1. Lê o `versionCode` instalado pelo canal nativo
   (`PackageManager.getPackageInfo(...).longVersionCode`). *(Minha decisão: o
   canal já existe para instalar; ler a versão por ele evita adicionar
   `package_info_plus`.)*
2. Lê `tag_name` de `releases/latest` e converte `AAAA-MM-DD.N` → `AAAAMMDDNN`
   com a mesma regra do `release.yml`. Tag que não bate o padrão: trata como
   "sem versão nova" (e, na checagem manual, diz que o release está num formato
   inesperado).
3. Nova se e só se o número do release for **maior** que o instalado.
4. O asset escolhido é o único cujo nome termina em `.apk`. Se houver zero ou
   mais de um, ou se faltar o `digest`, trata como "sem versão nova" — não
   instala o que não consegue conferir.

### 5.4 O aviso

Na tela "Minhas salas", um banner no topo da lista:

```
┌──────────────────────────────────────────────┐
│ Versão nova disponível: 2026-12-10.1         │
│ Você está na 2026-12-03.1.                   │
│                     [Agora não] [Atualizar]  │
└──────────────────────────────────────────────┘
```

- Nunca aparece dentro da sala.
- "Agora não" esconde até a próxima abertura do app. *(Minha decisão: não
  persistir a recusa. Lembrar a cada abertura é o comportamento que faz a
  versão nova de fato chegar, e um toque para dispensar é barato.)*
- Na tela de Configuração, uma linha "Versão" com a instalada (a tag), e o
  botão "Verificar atualização". Se houver nova, o mesmo "Atualizar" aparece
  ali.

### 5.5 Atualizar

Ao tocar "Atualizar":

1. **Mensagem esperando para subir?** Qualquer segmento pendente no
   `MessageUploader` conta, fresco ou atrasado: um atrasado também é fala que
   ninguém ouviu ainda e que morreria com o processo. Se houver, não começa:
   diz "Ainda há mensagens subindo. Tente de novo em instantes." Sem número:
   `pendingCount` conta segmentos de 5 s, não falas, e um número errado é pior
   que nenhum. *(Minha decisão.)* O uploader passa a expor a contagem de forma
   observável, para o botão poder refletir isso.
2. **Permissão de instalar.** Se `canRequestPackageInstalls()` é falso, explica
   em uma frase ("O Android precisa que você autorize o flycomm a instalar
   atualizações. É só desta vez.") e abre
   `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` para o pacote. Ao voltar para o
   app, confere de novo; autorizada, segue sozinho para o download. Negada,
   volta ao estado anterior sem erro.
3. **Download.** Diálogo **modal** com progresso (MB baixados / total) e
   "Cancelar". Enquanto ele roda, o piloto não navega — em particular, não
   entra em sala; o download nunca acontece com a sala aberta. *(Decidido.)*
   O arquivo vai para o diretório de cache do app. *(Minha decisão: o aviso
   mostra o tamanho antes — "≈ 61 MB" — porque na rampa é dado móvel.)*
4. **Conferência.** SHA-256 do arquivo contra o `digest` do asset. Diferente:
   apaga o arquivo e diz "O download veio corrompido. Tente de novo."
5. **Mensagem esperando para subir, de novo.** O download leva minutos, e
   segmentos atrasados de antes podem continuar na fila. Se houver pendência
   agora, o APK baixado e conferido **fica guardado**, o diálogo fecha com
   "Baixada. Instale quando as mensagens terminarem de subir.", e o banner
   troca "Atualizar" por "Instalar". **Nada instala sozinho**: o instalador só
   abre com um toque do piloto, e esse toque só existe em "Minhas salas" e na
   Configuração — nunca dentro da sala. O toque em "Instalar" repete a
   checagem do passo 1. *(Decidido.)*
6. **Instalador.** Entrega o APK ao instalador do sistema, sempre como
   resposta direta a um toque do piloto. Daí em diante é o
   Android: o piloto confirma, o processo do app é encerrado e substituído.
   Não há retorno de sucesso para o app velho — ele simplesmente morre. Se o
   piloto cancelar na tela do sistema, o app continua como estava.

Na abertura do app, APKs no cache que não sejam mais novos que o instalado são
apagados.

### 5.6 Falhas e o que o piloto vê

| Situação | O que acontece |
|---|---|
| Sem rede / GitHub fora na checagem automática | nada |
| Mesmo, na checagem manual | "Não deu para verificar: …" |
| Download interrompido | "O download parou. Tente de novo." O arquivo parcial é apagado. *(Sem retomar de onde parou: minha decisão, simplicidade.)* |
| SHA-256 não bate | apaga e "veio corrompido" |
| Permissão negada | volta ao banner, sem erro |
| Instalador do sistema recusa (assinatura diferente, Auto Blocker, verificação do Google) | o próprio Android mostra a mensagem; o app não tenta contornar |

---

## 6. Restrições de plataforma

- **Permissão `REQUEST_INSTALL_PACKAGES`** no manifesto, e autorização "instalar
  apps desconhecidos" concedida pelo piloto uma vez, por app (Android 8+).
- **`FileProvider`** declarado no manifesto, com caminho restrito ao
  subdiretório do cache onde o APK é salvo.
- **Verificação de desenvolvedor do Google.** Em vigor no Brasil desde
  30/09/2026. As páginas do Google se contradizem sobre se cobre APK instalado
  fora de lojas ([FAQ](https://developer.android.com/developer-verification/guides/faq.md.txt)
  diz que ainda não; [distribuição limitada](https://developer.android.com/developer-verification/guides/limited-distribution.md.txt)
  diz que pacote não registrado deixa de instalar). Esta feature **não muda**
  esse risco: o navegador, caminho atual, é também "outro app entregando um APK
  ao instalador". Se a regra passar a bloquear, bloqueia os dois, e a saída
  (conta gratuita de distribuição limitada, até 50 aparelhos) é fora deste
  escopo. `adb` continua isento, então teste de bancada não revela o problema.
- **Samsung Auto Blocker.** Ligado de fábrica em aparelhos que saíram com One UI
  6.1.1+. Bloqueia instalação feita por qualquer app que não seja loja — o
  navegador inclusive. Mesma situação do item anterior: não é risco novo.

---

## 7. O que fica com quem implementa

- Nome e forma do canal nativo e das classes Dart (sugestão: `lib/update/`,
  módulo novo ao lado de `room/`, `audio/`, `history/`, `ui/`).
- Como o `MessageUploader` expõe a contagem observável (`ValueListenable`,
  `Stream`, o que encaixar no estilo do app).
- Onde o serviço de atualização vive (`AppScope` é o lugar natural: o estado
  "APK baixado, esperando o toque em Instalar" precisa ser visto tanto em
  "Minhas salas" quanto na Configuração, e sobreviver ao piloto entrar e sair
  de sala). Ao reabrir o app, um APK guardado no cache só vale se ainda for
  mais novo que o instalado e o SHA-256 ainda bater; senão é apagado.
- Cálculo de SHA-256: pacote `crypto` (já está no `pubspec.lock` como
  transitiva; vira direta — conferir a versão antes de fixar).
- Testes de unidade: conversão de tag, comparação de versão, escolha de asset,
  decisão "pode instalar agora?" a partir das pendências. Fixture com o JSON
  real de `releases/latest`.

## 8. Como provar que funciona

O teste real exige **dois releases**: o primeiro APK com a feature precisa ser
instalado pelo caminho de hoje (navegador ou `adb`), e só o release seguinte
pode ser oferecido por ele. Ou seja, aceitar esta feature consome uma tag a
mais. No Samsung SM-A125M, pelo app, sem `adb`:

1. Abrir o app com o release N instalado e o N+1 publicado → banner aparece.
2. "Agora não" → some; reabrir o app → volta.
3. "Atualizar" pela primeira vez → pede a permissão; autorizar → baixa e abre o
   instalador sozinho.
4. Confirmar → app reabre na N+1 com o histórico intacto.
5. Com mensagem esperando para subir (servidor parado, falar algo) →
   "Atualizar" recusa. Baixar com o servidor de pé, derrubá-lo e falar antes
   de o download terminar → o banner vira "Instalar", e nada abre sozinho;
   entrar e sair da sala não instala nada.
6. Checagem manual com o app já na mais nova → "já está na mais nova".
