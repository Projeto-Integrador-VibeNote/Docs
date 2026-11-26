# Contrato HTTP do core-api (v2)

Base: caminho relativo `/api` (o proxy do Vite, e em produção o host do front, remove `/api` antes de chegar ao Go). JSON em UTF-8. Datas em RFC 3339. IDs são UUID.

**Sessão:** cookies httpOnly definidos pelo Go; o front usa `credentials: "include"` e nunca vê tokens. Toda rota exige login, salvo as marcadas como *pública*. Métodos que alteram dados exigem `Origin` permitido.

**Erro:** `{"error":{"code":"insufficient_credits","message":"Texto em português para o usuário"}}`

| HTTP | `code` |
|---|---|
| 400 | `invalid_input` |
| 401 | `unauthenticated`, `invalid_credentials` |
| 402 | `insufficient_credits` (vale para normal e premium) |
| 403 | `forbidden`, `account_suspended` |
| 404 | `not_found` (também para recurso privado de outra pessoa) |
| 409 | `conflict`, `email_in_use` |
| 413 | `file_too_large` |
| 415 | `unsupported_media` |
| 429 | `rate_limited` |
| 500 | `internal` |

**Paginação:** `?page=1&page_size=20` (máx. 50) → `{"items":[],"page":1,"page_size":20,"total":0}`.

## Tipos

```ts
type Preset = "piano" | "voz" | "voz_piano" | "instrumental" | "guitarra";
type Tier = "normal" | "premium";
type Status = "pending" | "separating" | "transcribing" | "done" | "error";
type Theme = string; // id de tema do front

interface Me {
  id: string; email: string; display_name: string; role: "user" | "admin"; theme: Theme | null;
  plan: { id: string; name: string };
  credits: Credits;
  followers: number; following: number;
}
interface Credits {
  allowance: number; period: "day" | "month"; remaining: number;  // franquia do plano na janela atual
  renews_at: string;                                              // quando a franquia renova
  balance: number;                                                // extras, não expiram
  available: number;                                              // remaining + balance
  costs: { normal: number; premium: number };
}
interface Plan { id: string; name: string; allowance: number; period: "day" | "month"; }
interface UserCard { id: string; display_name: string; followers: number; publications: number; is_following: boolean; }
interface Song { title: string; artist: string; }
interface MidiFile { stem: string; url: string; }           // URL pré-assinada, ~15 min
interface Version { id: string; source: "pipeline" | "edit"; label: string | null; created_at: string;
                    publication_id: string | null; }          // publicação ativa desta versão
interface JobSummary { id: string; song: Song; preset: Preset; tier: Tier; status: Status;
                       bpm: number | null; musical_key: string | null; created_at: string; finished_at: string | null; }
interface Job extends JobSummary {
  failed_stage: "upload" | "separation" | "transcription" | null; error_message: string | null;
  credits_charged: number; refunded: boolean;
  musical_mode: string | null; key_confidence: number | null;   // estimativas nos dois tiers (null se indisponíveis); validation_summary é null no premium
  validation_summary: Record<string, { aceitas: number; descartadas: number }> | null;
  stems_ready: string[];          // nomes das faixas já separadas
  versions: Version[];            // mais recente primeiro
}
interface Publication {
  id: string; version_id: string; job_id: string; song: Song; preset: Preset; tier: Tier;
  description: string | null; bpm: number | null; musical_key: string | null;
  author: { id: string; display_name: string };
  likes: number; liked: boolean; favorited: boolean; mine: boolean; published_at: string;
}
```

## Autenticação

| Rota | Corpo → resposta |
|---|---|
| `POST /auth/register` *(pública)* | `{email,password,display_name}` → 201 `Me` e sessão. Senha com 8 a 72 caracteres. Se o projeto exigir confirmação de e-mail: 202 `{"confirmation_required":true}` |
| `POST /auth/login` *(pública, rate limit)* | `{email,password}` → 200 `Me` |
| `POST /auth/logout` *(pública)* | → 204 |
| `GET /me` | → `Me` |
| `PATCH /me` | `{display_name?,theme?}` → `Me` |
| `PUT /me/email` *(rate limit)* | `{email,password}` → 200 `Me` com o e-mail novo, já confirmado; a sessão continua. `password` é a senha atual: errada → 401 `invalid_credentials` (não é fim de sessão); e-mail de outra conta → 409 `email_in_use`; limite por IP e por conta → 429. Enviar o próprio e-mail não muda nada |

## Jobs (biblioteca privada)

| Rota | Corpo → resposta |
|---|---|
| `POST /jobs` | multipart: `audio` (.mp3/.wav, máx. 30 MB), `title` (obrigatório), `artist`, `preset`, `tier`, `sanitize`, `dereverb` → 202 `Job`. 402 sem créditos |
| `GET /jobs?q=&status=` | página de `JobSummary`. `status=active` = não terminados |
| `GET /jobs/{id}` | `Job` (polling a cada 7 s) |
| `DELETE /jobs/{id}` | 204; 409 se em andamento |
| `GET /versions/{id}/files` | `{files: MidiFile[]}`. Dono, admin, ou qualquer logado se publicada |
| `POST /jobs/{id}/versions` | multipart: `midi` (um .mid, máx. 2 MB), `label?`, `parent_id?` → 201 `Version` (arquivo com stem `all`). Exige job `done` |

## Publicações e social

| Rota | Corpo → resposta |
|---|---|
| `POST /publications` | `{version_id,title?,artist?,description?}` → 201 `Publication`; republica se estava despublicada; 409 se removida pela moderação |
| `DELETE /publications/{id}` | autor despublica → 204 |
| `GET /publications?q=&author_id=&sort=recent\|popular` | biblioteca pública |
| `GET /publications/{id}` | `Publication` |
| `GET /me/publications` | minhas publicações |
| `GET /me/favorites` | favoritos |
| `PUT` / `DELETE /publications/{id}/like` | `{likes,liked}` (idempotente) |
| `PUT` / `DELETE /publications/{id}/favorite` | `{favorited}` (idempotente) |
| `GET /users/{id}` | `UserCard` |
| `PUT` / `DELETE /users/{id}/follow` | `UserCard`; 400 para si mesmo |
| `GET /users/{id}/followers`, `/users/{id}/following` | página de `UserCard` |

## Créditos

| Rota | Resposta |
|---|---|
| `GET /plans` *(pública)* | `{items: Plan[], costs:{normal,premium}}` |
| `GET /me/credits/transactions` | página de `{id,bucket:"allowance"\|"balance",amount,reason,job_id,note,balance_after,created_at}` |

## Admin (papel `admin`)

```ts
interface AdminUser { id: string; email: string; display_name: string; role: "user"|"admin";
  plan_id: string; credit_balance: number; credits_available: number; suspended: boolean; created_at: string; }
```

| Rota | Corpo → resposta |
|---|---|
| `GET /admin/users?q=` | página de `AdminUser` |
| `PATCH /admin/users/{id}` | `{display_name?,role?,plan_id?,suspended?}` → `AdminUser`. Admin não se rebaixa nem se suspende |
| `DELETE /admin/users/{id}` | 204; não a si mesmo |
| `POST /admin/users/{id}/credits` | `{amount,note?}` (negativo ajusta) → `AdminUser` |
| `GET /admin/publications?q=` | página de `Publication` + `removed: boolean` |
| `DELETE /admin/publications/{id}` | remove por moderação → 204 |

## Regras de borda

- **Origem:** `POST`, `PUT`, `PATCH` e `DELETE` sem `Origin` permitido (lista configurada ou o próprio host da API) → 403 `forbidden`.
- **JSON:** campos desconhecidos → 400 (inclusive `role` no cadastro). O limite de tentativas vale para cadastro, login e troca de e-mail.
- **Upload:** `title` e `preset` são obrigatórios; `tier` vazio vale `normal`; `bateria` não é aceito. Sem `sanitize`, arquivo sem assinatura MP3/WAV → 415. Se a fila falhar, responde 500 e o job fica na biblioteca como `error` (`failed_stage: "upload"`), estornado.
- **Status:** `pending` é o intervalo entre a cobrança e a publicação na fila; a resposta normal do upload já vem `separating`.
- **Tom:** em `Job`/`JobSummary`, `musical_key` é só a nota (`"G"`) e o modo vem em `musical_mode`; em `Publication`, `musical_key` combina os dois (`"G menor"`).
- **MIDI editado:** conteúdo que não é um MIDI padrão → 415. `parent_id` de outro job → 400.
- **Publicar:** versão já publicada, job não concluído ou removida pela moderação → 409. `published_at` é renovado ao republicar.
- **Despublicar:** publicação visível de outra pessoa → 403; invisível → 404. `GET /publications/{id}` mostra ao autor e ao admin também as que saíram do ar.
- **Listas:** `/me/publications` traz só as ativas. Autores suspensos somem da biblioteca, dos favoritos, das listas de seguidores e de `/users/{id}` (404). Curtir ou favoritar publicação invisível → 404.
- **Admin:** rebaixar, suspender ou excluir a si mesmo, deixar saldo negativo ou usar plano inexistente → 400 `invalid_input`.
- **Saúde:** `GET /health` *(pública)* → `{"status":"ok"}`.
