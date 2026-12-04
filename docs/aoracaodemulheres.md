# @aoracaodemulheres: fluxo "AMÉM" rodando nesta máquina

Este guia liga o OpenReply localmente (Linux, Docker e `cloudflared`) e monta a campanha **AMÉM** do Instagram **@aoracaodemulheres**: a pessoa comenta "amém" (ou manda "amém" por DM ou em resposta a um story), recebe uma resposta pública curta, é convidada a seguir o perfil e, depois de tocar no botão, recebe a oração da elevação e a imagem devocional.

> [!WARNING]
> **Em produção, tudo precisa ficar ligado 24 horas por dia: o web, o worker e o túnel (ou a hospedagem).**
> O Instagram entrega os comentários e DMs ao endereço público no momento em que acontecem. Se esta máquina desligar, hibernar, perder a internet ou se você rodar `npm run local:down`, **nada é respondido**. Comentários feitos nesse intervalo só são recuperados pela varredura do worker (até 72 h para trás) quando ele voltar, e DMs e toques em botão desse período se perdem.
> Para uso contínuo, use um túnel nomeado (endereço fixo) numa máquina que não desliga, ou hospede o app (veja [setup.md](setup.md)).

## Sumário

1. [Ligar e desligar](#1-ligar-e-desligar)
2. [Entrar no painel](#2-entrar-no-painel)
3. [O que colar na Meta](#3-o-que-colar-na-meta)
4. [Criar a campanha AMÉM](#4-criar-a-campanha-amém)
5. [Testar](#5-testar)
6. [Endereço fixo com túnel nomeado](#6-endereço-fixo-com-túnel-nomeado)
7. [Problemas comuns](#7-problemas-comuns)

## 1. Ligar e desligar

Pré-requisitos já instalados nesta máquina: Docker (com `docker compose`), Node 20+ e `cloudflared` em `~/.local/bin/cloudflared`.

```bash
npm run local:up      # liga tudo e imprime as URLs
npm run local:down    # desliga tudo, sem apagar dados
npm run local:status  # mostra o que está rodando e o /api/health público
```

O `local:up`:

1. Cria o `.env` a partir do `.env.example` na primeira vez, com segredos aleatórios (`NEXTAUTH_SECRET`, `ENCRYPTION_KEY`, `CRON_SECRET`, `WEBHOOK_VERIFY_TOKEN`). O `.env` está no `.gitignore` e nunca vai para o git. Os segredos não são impressos.
2. Sobe Postgres (porta 55432) e Redis (porta 56379) pelo `docker-compose.yml`, no projeto Docker `openreply-local`. As portas ficam em `POSTGRES_HOST_PORT` e `REDIS_HOST_PORT` no `.env`.
3. Roda `prisma migrate deploy`.
4. Abre um túnel HTTPS gratuito do Cloudflare (quick tunnel, `https://<nome-aleatório>.trycloudflare.com`) para a porta do web (3000, ou `WEB_PORT`) e grava esse endereço em `NEXTAUTH_URL`.
5. Faz o build de produção (`next build`, só quando o código mudou) e sobe `next start`. Para modo de desenvolvimento: `npm run local:up -- --dev`.
6. Sobe o worker de DMs e o agendador de tarefas (`scripts/cron.sh`, que renova o token do Instagram todo dia).
7. Espera `/api/health` responder `ok` localmente e pela URL pública, e imprime as URLs para colar na Meta.

Logs ficam em `.local/logs/` (`web.log`, `worker.log`, `tunnel.log`, `cron.log`, `build.log`, `prisma.log`).

O `local:down` para o túnel, o agendador, o web e o worker, e **para** (não remove) os contêineres do Postgres e do Redis. Os dados ficam nos volumes do Docker e voltam no próximo `local:up`. Só para apagar o banco local de vez (irreversível): `COMPOSE_PROJECT_NAME=openreply-local docker compose down -v`.

> [!IMPORTANT]
> **A URL do quick tunnel muda a cada `local:up`.** O script atualiza `NEXTAUTH_URL` sozinho, mas o callback do webhook e o redirect do OAuth cadastrados na Meta precisam ser trocados à mão a cada vez. Enquanto a Meta estiver com a URL antiga, nada chega. Para um endereço que não muda, use um [túnel nomeado](#6-endereço-fixo-com-túnel-nomeado).

## 2. Entrar no painel

O login é por link mágico no e-mail (Resend). Localmente não há serviço de e-mail: com `RESEND_API_KEY` vazio e `LOCAL_MAGIC_LINK_CONSOLE=true` (o `.env` gerado já vem assim), o link é escrito no log do web em vez de enviado.

1. Abra `<URL pública>/login`, digite seu e-mail e envie.
2. Rode `npm run local:login-link` e abra o link impresso **no mesmo navegador**.

O link vale por 24 horas e só uma vez. Esse modo nunca liga sozinho: em produção, sem a variável `LOCAL_MAGIC_LINK_CONSOLE=true`, o comportamento é o normal, e se `RESEND_API_KEY` ou `EMAIL_SERVER` estiverem preenchidos o e-mail é enviado de verdade.

Recomendado: como a URL é pública, preencha `ALLOWED_EMAILS=seu@email` no `.env` para que só você consiga entrar (reinicie com `local:down` e `local:up`).

## 3. O que colar na Meta

Ainda não existe app da Meta. Quando o dono criar, siga [setup.md, "The Meta app"](setup.md#the-meta-app) e use os valores abaixo. Todos aparecem no final do `npm run local:up` com a URL do momento.

| Onde na Meta | Valor |
| --- | --- |
| Webhook, Callback URL | `<URL pública>/api/webhook` |
| Webhook, Verify token | o valor de `WEBHOOK_VERIFY_TOKEN` no `.env` (mostre com `npm run local:verify-token`) |
| Webhook, campos assinados | `comments` **e** `messages` (sem `messages`, o gatilho por DM e as respostas a story não funcionam) |
| OAuth redirect URI | `<URL pública>/api/instagram/callback` |
| Política de privacidade | `<URL pública>/privacy` |
| Termos de serviço | `<URL pública>/terms` |
| Exclusão de dados | `<URL pública>/data-deletion` |

Para conferir o webhook antes de colar na Meta (troque o token pelo seu):

```bash
curl "<URL pública>/api/webhook?hub.mode=subscribe&hub.verify_token=<token>&hub.challenge=teste123"
# resposta esperada: teste123
```

### Qual login a Meta vai oferecer

Ao criar o app (tipo Business, caso de uso **Manage messaging and content on Instagram**), veja qual configuração aparece dentro do caso de uso. Apps criados a partir de outubro de 2026 normalmente só têm **API setup with Unified login** (issue [#104](https://github.com/diwenne/openreply/issues/104) do projeto original).

**Caminho A: API setup with Instagram login** (apps mais antigos)

1. Em Instagram, API setup with Instagram login, copie o Instagram app ID e o secret. Em App settings, Basic, copie o App secret.
2. No `.env`:
   ```
   INSTAGRAM_APP_ID=...
   INSTAGRAM_APP_SECRET=...
   FACEBOOK_APP_SECRET=...
   ```
3. Em Business login settings, cadastre o OAuth redirect URI da tabela.
4. Configure o webhook (callback, verify token, `comments` e `messages`).

**Caminho B: API setup with Unified login** (o mais provável)

1. No caso de uso, API setup with Unified login, Configure your app, **Create new configuration**. Mantenha `instagram_basic`, `instagram_manage_messages` e `instagram_manage_comments` (e `instagram_manage_insights` para os relatórios).
2. Adicione `business_management` à mesma configuração: adicione o produto **Facebook Login for Business**, abra Configurations, Edit na mesma configuração (mesmo ID) e inclua `business_management`. Sem ele o login funciona mas nenhuma conta do Instagram aparece ("No Instagram account is assigned to this login").
3. No campo Redirect URL da configuração, cadastre o OAuth redirect URI da tabela.
4. No `.env`:
   ```
   META_LOGIN_CONFIG_ID=<ID da configuração>
   META_APP_ID=<App settings, Basic, App ID>
   FACEBOOK_APP_SECRET=<App settings, Basic, App secret>
   ```
   `INSTAGRAM_APP_ID` e `INSTAGRAM_APP_SECRET` não são usados nesse caminho.
5. Configure o webhook na aba do Unified login, com os mesmos valores da tabela.

Nos dois caminhos:

- Reinicie (`npm run local:down` e `npm run local:up`) depois de editar o `.env`. Com o quick tunnel, a URL muda nesse reinício: atualize webhook e redirect na Meta com a URL nova.
- Adicione **@aoracaodemulheres como testador** do app e aceite o convite no Instagram (Configurações, Apps e sites, Convites de testador). Sem isso a conexão falha.
- Defina privacidade, termos e exclusão de dados e **publique o app** (Live). Em modo de desenvolvimento só o botão de teste do painel entrega eventos; comentários reais não chegam.
- A conta precisa ser Profissional (Business ou Creator).
- Se a conta já usou ManyChat ou outra ferramenta de DM, no Meta Business Suite, Configurações, Integrações, Conversation routing, remova o app antigo e dê ao app do OpenReply "Access all conversations" e "Take control of conversations". Sem isso o primeiro DM sai, mas o toque no botão falha com "not the thread owner".
- Conecte a conta no painel em Settings, Connect Instagram.

A imagem depois da oração funciona com os dois caminhos: o worker envia pelo `graph.instagram.com` (Instagram login) ou pelo `graph.facebook.com` (Unified login), conforme o token da conta.

## 4. Criar a campanha AMÉM

No painel, **Campanhas, Nova campanha**, com a conta @aoracaodemulheres selecionada:

| Campo | Valor |
| --- | --- |
| Nome | `AMÉM — oração da elevação` |
| Quando alguém comentar em | o reel ou post que pede "comente AMÉM" (recomendado). "Qualquer publicação ou reel" também funciona, mas numa conta católica "amém" é comentário comum em tudo, e cada um vira uma DM. |
| E este comentário tem | uma ou mais palavras específicas: `amem, amém`. O comparador já ignora acentos e maiúsculas, então "Amém", "AMEM" e "amem!" disparam. Deixe "Corresponder parte da palavra" desligado. |
| Também responder quando alguém enviar uma DM | **ligado**. Cobre DM direta e resposta a story com "amém". |
| Responder aos comentários na publicação | **ligado**, com respostas curtas, por exemplo: `Amém! 🙏 Te enviei uma DM 💛`, `Amém! Olha sua DM 🌷`, `Enviei a oração na sua DM 🙏` (uma é sorteada a cada vez). |
| DM de abertura | **ligada** (veja o porquê abaixo). Mensagem: `Amém! 🙏 Toque no botão abaixo para receber a oração da elevação.` Botão: `Quero a oração` |
| Primeiro, a exigência de seguir | **ligada**. Mensagem: `Para receber a oração, siga o @aoracaodemulheres e depois toque no botão abaixo 🙏` Botão: `Já sigo ✅` (até 20 caracteres) |
| Mensagem final (uma DM com link) | o texto abaixo, sem link |
| Imagem depois da mensagem | `/devocionais/elevacao.png` |
| Mensagem de agradecimento | desligada |

Texto da mensagem final:

```text
Que alegria você por aqui! 🌷 Aqui está a oração para rezar na elevação, no domingo:
✝️ Quando o padre levantar a hóstia, olhe para ela e diga: "Meu Senhor e meu Deus!" (Jo 20,28)
🍷 Quando ele elevar o cálice, reze esta oração antiga: "Salve, Sangue precioso que corre das chagas de Nosso Senhor Jesus Cristo crucificado e lava os pecados do mundo inteiro."
🙏 Depois, incline a cabeça e adore em silêncio.
Salve esta mensagem para lembrar na missa. Que Nossa Senhora te acompanhe! 💛
```

### Por que ligar a DM de abertura

A imagem é uma segunda mensagem. O Instagram só deixa mandar mais de uma mensagem quando a pessoa abriu a conversa: tocou num botão, mandou uma DM ou respondeu um story. A resposta a um comentário (private reply) é uma mensagem só.

- **Com a DM de abertura:** comentário, DM de abertura com botão, toque, checagem de "segue?", (convite para seguir e toque em "Já sigo" se ainda não segue), **oração e imagem**. Todo mundo recebe a imagem.
- **Sem a DM de abertura:** quem ainda não segue recebe o convite, toca em "Já sigo" e recebe oração e imagem. Mas quem **já segue** recebe a oração direto na resposta ao comentário, e aí **a imagem não vai** (o DM Logs registra o motivo).
- **Por DM ou resposta a story:** quem segue recebe oração e imagem na hora; quem não segue recebe o convite e, depois do toque, oração e imagem.

### A imagem

A imagem `public/devocionais/elevacao.png` é servida pelo próprio app em `<URL pública>/devocionais/elevacao.png`. Gravar o caminho (`/devocionais/elevacao.png`) em vez da URL completa faz a campanha continuar funcionando quando a URL do túnel muda: o worker monta a URL com o `NEXTAUTH_URL` do momento do envio. Uma URL https completa de outro lugar também é aceita.

A imagem é enviada como anexo (`attachment.type = image`, `payload.url`) logo depois da mensagem final, na mesma conversa. Se ela falhar, a oração continua marcada como enviada e o erro aparece no DM Logs (coluna `imageError` da tabela `DmLog`; `imageSentAt` marca o envio). Conexões pelo Zernio não enviam a imagem: o texto sai e o motivo fica registrado.

**Alternativa sem anexo:** em vez da imagem, use o botão de link da mensagem final. Clique em "+ Adicionar um link", cole `<URL pública>/devocionais/elevacao.png` e use o rótulo `Ver a imagem 🙏`, deixando o campo de imagem vazio. A pessoa recebe a oração com um botão que abre a imagem no navegador. Desvantagem: o link guarda a URL completa, então com o quick tunnel ele quebra a cada reinício (com túnel nomeado ou hospedagem, não).

## 5. Testar

1. `npm run local:status` deve mostrar `"status":"ok"` com `database`, `redis` e `worker` saudáveis.
2. De **outra** conta do Instagram (o OpenReply ignora comentários da própria conta), comente "amém" no reel escolhido.
3. Confira a resposta pública, a DM de abertura, o convite para seguir, a oração e a imagem.
4. Mande "amém" por DM de outra conta para testar o gatilho por DM.
5. No painel, DM Logs mostra cada envio. Para investigar: `.local/logs/worker.log` e as tabelas `WebhookEvent`, `DmLog` e `OperationalEvent`.

## 6. Endereço fixo com túnel nomeado

Exige uma conta Cloudflare (gratuita) e um domínio com DNS no Cloudflare. Nada disso é criado pelos scripts.

1. No painel da Cloudflare: Zero Trust, Networks, Tunnels, **Create a tunnel** (tipo Cloudflared). Dê um nome (por exemplo `openreply`) e copie o **token** do comando de instalação (`cloudflared service install <token>`; não precisa rodar o comando).
2. Em **Public hostname**, crie `openreply.seudominio.com.br` apontando para o serviço `http://localhost:3000`.
3. No `.env`:
   ```
   LOCAL_TUNNEL=named
   LOCAL_PUBLIC_URL=https://openreply.seudominio.com.br
   CLOUDFLARE_TUNNEL_TOKEN=<token>
   ```
4. `npm run local:down` e `npm run local:up`. O `NEXTAUTH_URL` passa a ser o endereço fixo, e as URLs na Meta só precisam ser cadastradas uma vez.

O token é um segredo: fica só no `.env` e é passado ao `cloudflared` por variável de ambiente, não pela linha de comando.

Outras opções: `LOCAL_TUNNEL=none` sobe só em `http://localhost:3000`, sem acesso da Meta. Para rodar tudo em contêineres que voltam sozinhos depois de reiniciar a máquina, veja "Run the whole stack in Docker" em [setup.md](setup.md#run-the-whole-stack-in-docker).

## 7. Problemas comuns

| Sintoma | Causa provável |
| --- | --- |
| Nada acontece ao comentar | App da Meta não publicado; webhook com URL antiga do quick tunnel; campo `comments` não assinado; máquina ou túnel desligado. |
| DM por "amém" não responde | Campo `messages` não assinado no webhook, ou "também responder quando alguém enviar uma DM" desligado. |
| Primeira DM chega, o toque no botão não | Outro app (ManyChat etc.) é dono da conversa. Veja Conversation routing na seção 3. |
| Oração chega sem a imagem | DM de abertura desligada e a pessoa já segue (seção 4), ou a URL da imagem não abre publicamente. Veja `imageError` no DM Logs. |
| `/api/health` com `worker.healthy: false` | Worker parado: veja `.local/logs/worker.log` e rode `npm run local:up` de novo após `local:down`. |
| `Insufficient Developer Role` ao conectar | @aoracaodemulheres não é testadora do app ou não aceitou o convite. |
| Login: `local:login-link` não acha link | Peça o link em `/login` primeiro. Se `RESEND_API_KEY` estiver preenchido, o link vai por e-mail. |
