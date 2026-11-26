# Notefy: relatório de entrega

Data: 26/11/2026. Branch `feat/entrega` nos repositórios (`core-api`, `frontend`, `transcription-service`, `mt3-service`, `Docs` e a raiz de infraestrutura). **Nada foi commitado nem enviado.** O deploy na nuvem não foi feito.

Contrato HTTP: [API.md](API.md). Regras do banco: [banco/README.md](banco/README.md).

## 1. Concluído por frente

| Frente | Situação | O que existe |
|---|---|---|
| A. Banco | Concluída (local) | Migração em `supabase/migrations/`, RLS ligada sem policies, planos, custos, extrato, publicações e social |
| B. Autenticação e segurança | Concluída | Supabase Auth atrás do Go, cookies httpOnly, renovação transparente, logout que revoga, suspensão, admin inicial, checagem de `Origin`, limite de tentativas |
| C. Bibliotecas e social | Concluída | Biblioteca privada, minhas publicações, favoritos, explorar, publicar/despublicar, edição salva como nova versão, curtir, favoritar, seguir, administração, URLs pré-assinadas |
| D. Planos, créditos e estado do job | Concluída | Estado no Postgres, débito transacional, estorno em falha, eventos repetidos ou atrasados ignorados, encerramento de job parado, premium roteado ao MT3, `bateria` recusada |
| E. Design system | Concluída | Cinco temas (Ensaio, Cereja, Madrugada, Estúdio, Anil), contraste AA conferido por script, tema salvo no navegador e no perfil |
| F. Páginas | Concluída | Todas as telas sobre a API real, com modo simulado separado |
| G. Editor de MIDI | Concluída | Selecionar, desenhar, dividir, apagar, juntar, duplicar, quantizar, grade, desfazer/refazer, salvar e publicar |
| H. Integração e verificação | Concluída com eventos simulados | Ver abaixo. O pipeline real (Modal) não foi exercitado |

Regras de créditos em vigor: plano gratuito com 10 créditos por dia, normal custa 2 e premium custa 5 (5 normais ou 2 premium por dia).

## 2. Verificação (frente H)

### Como foi feita

- Chrome headless contra o `core-api` real, Supabase local, Redis e MinIO, com `npm run dev` em modo real.
- Os workers `separator`, `transcriber` e `mt3` **não** foram iniciados e o Modal **não** foi chamado. O código real de cada worker leu as mensagens publicadas pelo Go, usou o MinIO e publicou os eventos; só o Modal, o ffmpeg/librosa e a inferência foram substituídos. Os MIDIs foram os de `frontend/public/fixtures` e os stems eram arquivos falsos.

### Resultados

| Verificação | Resultado |
|---|---|
| Fluxos no navegador, desktop (1366 px) e celular emulado (375 px), mais créditos | 252 de 252 verificações |
| Roteiro de fumaça da API com workers simulados | 85 de 85 |
| `go test ./...` (inclusive integração com `TEST_DATABASE_URL`) e `go vet` | passou |
| `npm run build` | passou |
| `npx vitest run` | 28 de 28 |
| `npm run check:contrast` | passou (pior par de texto: 4,96:1) |
| `pytest` do `mt3-service` | 11 de 11 |

Cobertura no navegador: cadastro, saída, login, upload, etapas de processamento, editor (juntar, salvar, recarregar), publicar, segundo usuário (busca, ordem, curtir, favoritar, seguir, baixar), despublicar e republicar, excluir transcrição, três temas e persistência em outro navegador, renovação e expiração de sessão, administração (editar, trocar plano, conceder créditos, suspender, reativar, remover publicação, excluir usuário), bloqueio de usuário comum no admin e em MIDI alheio, URL pré-assinada carregada pelo navegador (CORS do MinIO), ausência de rolagem horizontal nas telas visitadas, os cinco presets no tier normal, premium via MT3 e estornos.

Mensagens das filas: os formatos publicados pelo Go são lidos pelos três workers sem alteração, e os eventos deles são aceitos pelo orquestrador.

### Correções feitas nesta frente

1. Player (`Waterfall.tsx`): ao trocar para o modo de edição, o desenho com largura quase zero gerava exceção (`roundRect` com raio negativo).
2. Editor no celular (`Editor.tsx`): o seletor de versão encolhia até ficar ilegível no modo "Ouvir".
3. Republicar publicação removida pela moderação mostrava uma mensagem genérica; agora explica o motivo (mesmo código `409 conflict`).
4. `frontend/README.md` apontava rotas antigas; `docker-compose.yml` ganhou nota sobre o Supabase e sobre o custo do Modal.

### Não verificado

- Pipeline real com Modal (separação, MT3) e inferência do transcriber; qualidade musical dos MIDIs.
- Upload de MP3 real e efeito das opções "Reparar arquivo" e "Reduzir reverberação".
- Aparelhos reais, Safari e Firefox; gestos de toque no editor (no teste, a seleção para juntar usou o teclado); áudio audível.
- Expiração natural do token (1 h): foi simulada apagando os cookies.
- Modo simulado no navegador (só os testes automatizados dele rodaram).
- Confirmação de e-mail ligada (resposta 202 no cadastro).
- Build das imagens e execução dos três workers em container.

## 3. Pendências

- **Atualizar `pgx` e `jwt` e rodar `govulncheck`:** bloqueado pelo classificador de permissões. Aguarda decisão do usuário; não foi tentado de novo. Versões atuais: `pgx` v5.7.6 e `golang-jwt` v5.3.0.
- Executar o pipeline real uma vez com Modal (gera custo), um áudio por preset e um premium.
- Excluir transcrição ou usuário deixa linhas órfãs em `songs` (título e artista, sem dono). Decidir se devem ser apagadas, principalmente pela regra "excluir usuário apaga tudo dele".
- Recuperação de senha não existe (a troca de e-mail é feita no perfil). Login com Google ficou só como ponto de extensão.
- Documentos desatualizados: `REQUISITOS-FRONTEND.md` (API antiga), partes de `ARQUITETURA.md` e `APRESENTACAO.md`, opções de front citadas em `mt3-service/README.md`; `core-api/README.md` é mínimo.
- Antes de commitar: `frontend/.claude/` aparece como não versionado e não deve entrar.
- Sobras antigas no ambiente local (anteriores a esta verificação, não apagadas): objetos no bucket `notefy-audio` e chaves `job:*` no Redis.

## 4. Riscos conhecidos

- **Limites do MT3:** teto **global** de 40 chamadas por dia (UTC), contado **por stem** (`voz_piano` conta 2), e áudio de no máximo **360 s**. Ao estourar, o job falha e os créditos voltam.
- **Pipeline real não exercitado:** modelos, tempos, tamanhos de arquivo e erros do Modal podem revelar problemas.
- **Limite de tentativas atrás de proxy:** com `TRUST_PROXY_HEADERS=false`, todos os usuários que chegam pelo mesmo proxy dividem as 10 tentativas por minuto de login e cadastro. Em produção, ligar somente se o proxy escrever `X-Forwarded-For` de forma confiável, e conferir qual IP chega.
- **Jobs perdidos:** se um worker cair, o job só vira erro com estorno após `JOB_TIMEOUT` (2 h, contando a espera na fila). Um resultado que chegue depois é ignorado, mesmo com custo já gasto.
- **Fila sem confirmação:** a mensagem sai do Redis ao ser lida.
- **Redis local sem senha e MinIO de imagem `bitnamilegacy`** (sem atualizações): rever antes de expor.
- O compose não define política de reinício. Em uma das subidas o `core-api` registrou banco e Redis indisponíveis no início e passou a responder em seguida.

## 5. Rodar localmente do zero (Windows PowerShell)

Requisitos: Docker Desktop, Node 22. Go e Python só para os testes. Todos os comandos partem da pasta raiz do projeto.

### Modo simulado (sem backend)

```powershell
cd frontend
npm install
npm run dev:mock
```

Abra http://localhost:5173. Contas de demonstração: `ana@notefy.dev` e `admin@notefy.dev`, senha `notefy123`. Os dados voltam ao início ao recarregar.

### Modo real

1. Copie os arquivos de ambiente (não sobrescreve os existentes):

```powershell
foreach ($d in ".", "core-api", "frontend", "Stem-Sep-Service", "transcription-service", "mt3-service") {
  if (-not (Test-Path "$d\.env")) { Copy-Item "$d\.env.example" "$d\.env" }
}
```

2. Suba o banco e o login (as migrações são aplicadas na primeira subida):

```powershell
npx supabase@3.4.0 start
npx supabase@3.4.0 status -o env   # mostra chaves secretas: não compartilhe
```

3. Edite os `.env`:
   - raiz: `MINIO_ROOT_USER` e `MINIO_ROOT_PASSWORD`;
   - `core-api\.env`: senha em `DATABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `MINIO_ACCESS_KEY` e `MINIO_SECRET_KEY` (iguais aos da raiz), `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `COOKIE_SECURE=false`;
   - workers (só para o pipeline real): mesmas credenciais do MinIO.

4. Suba a API com Redis e MinIO, sem os workers:

```powershell
docker compose up -d --build core-api
Invoke-RestMethod http://127.0.0.1:8080/health
```

5. Frontend:

```powershell
cd frontend
npm install
npm run dev
```

Confira `VITE_USE_MOCK=false` em `frontend\.env`. O Vite encaminha `/api` para o `core-api`. Sem workers, os envios ficam em "Separando" e viram erro com estorno após `JOB_TIMEOUT`.

6. Pipeline completo (**gasta crédito do Modal**): publique os apps no Modal (`mt3-service/README.md` e `Stem-Sep-Service/README.md`), preencha `AUDIO_SEPARATOR_API_URL`, `MODAL_TOKEN_ID` e `MODAL_TOKEN_SECRET`, e rode `docker compose up -d --build`.

Para parar: `docker compose stop` e `npx supabase@3.4.0 stop`. `npx supabase@3.4.0 db reset` **apaga os dados** e reaplica as migrações.

### Testes

```powershell
cd core-api
$env:TEST_DATABASE_URL = "postgresql://postgres:SENHA@127.0.0.1:54322/postgres"   # opcional: integração
go test ./...
cd ..\frontend
npm run build
npx vitest run
npm run check:contrast
cd ..\mt3-service
python -m pytest tests
```

## 6. Criar um administrador

- **Pela configuração:** defina `ADMIN_EMAIL` e `ADMIN_PASSWORD` em `core-api\.env` e rode `docker compose up -d core-api`. A conta é criada se não existir. Uma conta já existente só é promovida se a senha configurada for a dela.
- **Por outro admin:** Administração, Usuários, Editar, Papel.
- **Por SQL** (local; na nuvem, use o SQL Editor do Supabase):

```powershell
docker exec supabase_db_notefy psql -U postgres -c "update public.profiles set role = 'admin' where id = (select id from auth.users where email = 'pessoa@exemplo.com');"
```

## 7. Levar para a nuvem (ainda não feito)

1. **Supabase:** criar o projeto e aplicar o esquema.

```powershell
npx supabase@3.4.0 login
npx supabase@3.4.0 link --project-ref <ref>
npx supabase@3.4.0 db push
```

2. **Chaves de assinatura:** em Auth, usar chaves assimétricas (JWT signing keys). O `core-api` valida os tokens pelo JWKS.
3. **Auth:** decidir sobre confirmação de e-mail (e configurar SMTP), URL do site e senha mínima de 8 caracteres.
4. **Variáveis do `core-api`:** `DATABASE_URL` (conexão direta ou pooler, com TLS; `DB_QUERY_EXEC_MODE=exec`), `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (segredo), `SUPABASE_JWT_ISSUER` e `SUPABASE_JWKS_URL` vazios, `COOKIE_SECURE=true`, `ALLOWED_ORIGINS` com o domínio do front, `TRUST_PROXY_HEADERS` conforme o proxy, `ADMIN_*`, `REDIS_URL`, `MINIO_*`, `MINIO_PUBLIC_ENDPOINT` e `MINIO_PUBLIC_USE_SSL=true`.
5. **Frontend:** `npm run build` e publicar `dist/` com `VITE_USE_MOCK=false`. O host precisa de um rewrite **na mesma origem** de `/api/*` para o Go **removendo o prefixo `/api`**, e de fallback para `index.html` nas demais rotas. Confirmar que o rewrite aceita upload de 30 MB e respostas demoradas.
6. **Hospedagem:** uma VM ou serviço de containers para o Go, Redis (com senha e sem porta pública), MinIO (HTTPS, volume persistente, `MINIO_CORS_ORIGINS` com o domínio do front) ou outro armazenamento compatível com S3, e os três workers. O `transcriber` precisa de memória ou GPU; `separator` e `mt3` precisam das credenciais do Modal. Definir também um limite de gasto no Modal.
7. Antes de abrir ao público: resolver a pendência de dependências, configurar backup, reinício automático e logs.
