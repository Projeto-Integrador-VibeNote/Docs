# Requisitos do frontend — contrato com a API do Notefy

Estado verificado em **2026-09-30** contra a API rodando (`core-api`, `main`).
Tudo abaixo foi conferido no código e/ou testado com requisições reais; o que
**não** foi verificado está marcado como tal. A fonte da verdade do contrato é
`core-api/internal/handlers/audio_handler.go` e `core-api/internal/routes/routes.go`.

## 1. Visão geral

O usuário envia um áudio (MP3 ou WAV) e escolhe o que quer transcrever. A API
cria um *job* e o frontend acompanha por **polling** até ele terminar, quando
recebe um link para baixar o MIDI.

```
POST /upload-file ──► 202 { job_id }
        │
        ▼
GET /result?id=<job_id>   (repetir a cada 5–10 s)
   na_fila ─► transcrevendo ─► concluido (midis + metadados)
        └──────────┴────────► falhou (etapa + erro)
```

Não existe WebSocket/SSE, cancelamento, retry, listagem de jobs nem progresso
percentual. Só essas duas rotas fazem o trabalho.

## 2. Ambiente

| Item | Valor (dev) |
|---|---|
| Base URL da API | `http://localhost:8080` (ou `http://127.0.0.1:8080`) |
| MinIO (download do MIDI) | `http://localhost:9000`, já embutido na `midi_url` |

- Tornar a base URL **configurável** (variável de ambiente do build); não fixar no código.
- As portas publicam **só em IPv4 local**. `localhost` funciona porque o `::1`
  é recusado e o cliente cai para IPv4.
- Em produção o host da `midi_url` depende da variável `MINIO_PUBLIC_ENDPOINT`
  do `core-api`. Sem ela a URL sai com o host interno (`minio:9000`) e **não abre**.

## 3. CORS — bloqueante para frontend em outra origem

**Estado atual: a API não implementa CORS** (`routes.go` tem só um `TODO`).
Verificado: `OPTIONS /upload-file` responde `405` e nenhuma resposta traz
cabeçalho `Access-Control-*`.

Consequência num navegador com o frontend em outra origem (ex.:
`localhost:5173`): o `POST` multipart é uma requisição "simples" e **chega** ao
servidor (o job é criado), mas o navegador **bloqueia a leitura da resposta**.
O `fetch` falha com `TypeError` e o frontend nunca fica sabendo o `job_id`.

Até o backend ter CORS, o frontend deve:

- **em dev:** usar proxy do dev server (ex.: Vite `server.proxy` de `/upload-file`
  e `/result` para `http://127.0.0.1:8080`) e chamar sempre caminhos relativos;
- **em produção:** servir frontend e API sob a mesma origem (reverse proxy), ou
  aguardar o backend liberar a origem do frontend.

Se o backend implementar CORS, o frontend precisa de: `Access-Control-Allow-Origin`
com a origem **explícita** (não `*` caso use cookies), e `Allow-Methods: GET, POST`.

O **MinIO já tem CORS** (testado: ecoa o `Origin`, aceita preflight `GET`), então
baixar o MIDI direto dele funciona de qualquer origem.

## 4. Endpoints

### 4.1 `POST /upload-file` — cria o job

`Content-Type: multipart/form-data` (deixar o navegador montar o *boundary*;
**não** setar o header na mão).

| Campo | Tipo | Obrig. | Regra |
|---|---|---|---|
| `audio` | arquivo | sim | `.mp3` ou `.wav` (extensão, sem diferenciar maiúscula) |
| `preset` | texto | não* | um de: `piano`, `voz`, `voz_piano`, `instrumental`, `guitarra`, `bateria` |
| `sanitizar` | texto | não | `true`/`false` (aceita também `1`/`0`, `t`/`f`); ausente ou vazio = `false` |
| `dereverb` | texto | não | idem |

\* Sem `preset` o servidor assume `instrumental`. **O frontend deve sempre enviar o preset explicitamente.**

**Resposta de sucesso — `202 Accepted`, JSON:**

```json
{ "job_id": "d791ff36-d34f-4529-8dfe-eb3387fe3b9a", "status": "na_fila" }
```

**Erros** (verificados; o corpo é **`text/plain`**, não JSON):

| HTTP | Mensagem | Causa | O que o front faz |
|---|---|---|---|
| 400 | `campo de arquivo ausente ou inválido` | sem o campo `audio` | bug do front |
| 400 | `preset inválido` | preset fora da lista | bug do front |
| 400 | `campo sanitizar inválido: use true ou false` | booleano inválido | bug do front |
| 400 | `campo dereverb inválido: use true ou false` | idem | bug do front |
| 413 | `arquivo ausente ou maior que o limite permitido` | corpo > 32 MiB **ou** não-multipart | pedir arquivo menor |
| 415 | `tipo de arquivo não suportado: envie um .mp3 ou .wav` | extensão errada | mensagem ao usuário |
| 500 | `falha ao armazenar o arquivo` / `falha ao registrar o job` / `falha ao enfileirar o processamento` | falha interna | "tente de novo" |

Regras que o frontend **deve** aplicar antes de enviar:

- Validar extensão `.mp3`/`.wav` no cliente.
- Validar tamanho no cliente. O limite é **32 MiB no corpo inteiro** (arquivo + campos).
  Usar **30 MB** como teto na UI. Atenção: **WAV sem compressão passa disso com ~3 min**
  de áudio (44,1 kHz, 16 bits, estéreo ≈ 10 MB/min); MP3 de 4 min (~5 MB) passa folgado.
- **Desabilitar o botão após o clique.** Não há chave de idempotência: cada `POST`
  bem-sucedido cria um job novo e dispara processamento (custo de GPU no Modal).
- A API **não** valida o conteúdo do arquivo (só a extensão). Um arquivo corrompido
  ou com extensão falsa só falha depois, como `falhou` na etapa `separacao`.

### 4.2 `GET /result?id=<job_id>` — estado do job

Resposta `200` em JSON. Campos comuns: `job_id`, `status`, `preset`.

**`status` possíveis:**

| status | Significado real | Campos extras |
|---|---|---|
| `na_fila` | do upload até o **fim da separação** (inclui o trabalho em andamento) | — |
| `transcrevendo` | separação pronta, transcrição em andamento | — |
| `concluido` | terminou | `midis` (lista, 1 por stem), `midi_url` (só se houver 1 MIDI), `metadados_musicais`, `resumo_validacao` |
| `falhou` | alguma etapa falhou | `etapa` (`"separacao"` ou `"transcricao"`), `erro` (texto) |

> **Não existe status `separando`.** `na_fila` dura vários minutos e **não** quer dizer
> "parado esperando vaga". A UI deve tratá-lo como "processando (etapa 1 de 2)".

**Exemplo `concluido`:**

```json
{
  "job_id": "d791ff36-…",
  "status": "concluido",
  "preset": "piano",
  "midis": [
    { "stem": "Piano", "midi_url": "http://localhost:9000/notefy-audio/d791ff36-…/midi/piano.mid?X-Amz-…" }
  ],
  "midi_url": "http://localhost:9000/notefy-audio/d791ff36-…/midi/piano.mid?X-Amz-…",
  "metadados_musicais": {
    "bpm": 135.99,
    "tonalidade": { "nota": "G", "modo": "menor", "tonalidade": "G menor", "confianca": 0.795 }
  },
  "resumo_validacao": { "Piano": { "aceitas": 1611, "descartadas": 56 } }
}
```

**Exemplo `concluido` com mais de um stem (`voz_piano`):** a lista traz **um MIDI por stem**, na
ordem do preset, e **não há `midi_url`** (não existe "o" MIDI do job). Os MIDIs **não são
somados** num arquivo único.

```json
{
  "job_id": "…",
  "status": "concluido",
  "preset": "voz_piano",
  "midis": [
    { "stem": "Vocals", "midi_url": "http://localhost:9000/notefy-audio/…/midi/vocals.mid?X-Amz-…" },
    { "stem": "Piano",  "midi_url": "http://localhost:9000/notefy-audio/…/midi/piano.mid?X-Amz-…" }
  ],
  "metadados_musicais": { "bpm": 100.0, "tonalidade": { "…": "…" } },
  "resumo_validacao": { "Vocals": { "aceitas": 5, "descartadas": 1 }, "Piano": { "aceitas": 10, "descartadas": 2 } }
}
```

> **O frontend deve ler `midis`**, não `midi_url`. `midi_url` só continua existindo, quando há exatamente um
> MIDI, para quem foi escrito antes da lista; é legado e pode sair. Renderizar um botão de download por item
> de `midis`, rotulado pelo `stem` (`Piano`, `Vocals`…).

**Exemplo `falhou`:**

```json
{ "job_id": "…", "status": "falhou", "preset": "bateria", "etapa": "transcricao", "erro": "A transcricao de bateria ainda nao esta disponivel.\n…" }
```

**Erros:** `400 id do job não informado` · `404 job não encontrado` · `500 falha ao consultar o job` ·
`500 falha ao gerar o link de download` (só quando `concluido`). Também `text/plain`.

### 4.3 `GET /`

Devolve `200` com o texto `Hello World`. Serve apenas para saber se o processo está no ar.
Qualquer outro `GET` desconhecido responde `404`.

### 4.4 Autenticação — **ainda não existe**

| Rota | Estado |
|---|---|
| `POST /auth/register` | `501 Not Implemented` (sem corpo) |
| `POST /auth/login` | `501 Not Implemented` |
| `POST /auth/logout` | `204` (só limpa o cookie `sessao`) |
| Google OAuth | não existe rota |

`/upload-file` e `/result` estão **abertos** (sem login) e não ligam o job a um usuário.
O frontend **não deve** depender de sessão hoje: tratar telas de login/cadastro como
funcionalidade desligada (feature flag). Quando o login existir, a sessão será um cookie
`sessao` *HttpOnly*, e as chamadas precisarão de `credentials: "include"` (o que exige
CORS com origem explícita, ver seção 3).

## 5. Presets

| `preset` | O que extrai | Transcritor | Estado |
|---|---|---|---|
| `piano` | piano/melodia | ByteDance piano | **testado ponta a ponta** |
| `voz` | melodia vocal | torchcrepe | implementado, **não testado** |
| `voz_piano` | voz + piano (**2 MIDIs separados**, um por stem) | torchcrepe + ByteDance | implementado, **não testado** |
| `instrumental` | base instrumental | Basic Pitch | implementado, **não testado** |
| `guitarra` | guitarra | Basic Pitch | implementado, **não testado** |
| `bateria` | — | — | **indisponível: não oferecer** |

- **`bateria` deve ficar fora da UI.** A API aceita o valor (`202`), gasta a separação
  inteira no Modal e só então o job termina `falhou` na etapa `transcricao`
  (sem modelo de bateria com licença comercial). O backend deveria rejeitá-lo com `400`;
  até lá, é responsabilidade do frontend.
- Para `piano`, o que hoje alimenta o transcritor é o **stem instrumental inteiro**
  (sem a etapa que isolava o piano). Não prometer "piano isolado": podem aparecer notas
  de outros instrumentos.
- As chaves de `resumo_validacao` dependem do preset (`Piano`, `Vocals`, …). Não
  hardcodar; iterar sobre o objeto.

## 6. Opções de pré-processamento (`sanitizar`, `dereverb`)

Dois *checkboxes* independentes, **desligados por padrão**.

| Opção | Efeito | Quando sugerir |
|---|---|---|
| `sanitizar` | conversão para WAV em modo tolerante: o ffmpeg pula trechos corrompidos em vez de abortar | arquivo com cabeçalho MP3 quebrado / baixado de ferramenta de terceiros |
| `dereverb` | remove reverberação (WPE) antes de separar | gravação com muita reverberação; **adiciona ~1 min** em faixa de 4 min |

A conversão para WAV acontece **sempre**, com ou sem as opções. Enviar sempre as duas
chaves explicitamente (`"true"` / `"false"`), mesmo desligadas.

## 7. Ciclo de vida e polling

- **Intervalo:** 5–10 s. Parar ao receber `concluido` ou `falhou`.
- **Duração não é previsível.** Mesma faixa de 3:49, em CPU: **8 min 35 s** (com dereverb)
  e **19 min 41 s** (sem dereverb, transcritor em outra imagem). Não exibir ETA. Usar
  indicador indeterminado, e um teto de espera de UI generoso (sugestão: 60 min) com
  mensagem "está demorando mais que o normal".
- **Persistir o `job_id`** (ex.: `localStorage`). O job fica no Redis **sem expiração**,
  então retomar o acompanhamento após recarregar a página funciona. Não há endpoint de
  listagem: o histórico do usuário só existe no cliente.
- **Erros transitórios no polling** (rede, `500`): repetir com *backoff*; não marcar o
  job como falho por causa deles.
- **`falhou`:** mostrar mensagem amigável + `etapa`; o `erro` é técnico (pode ter várias
  linhas) e vai num "detalhes" recolhível. **Não há retry:** a saída é enviar de novo
  (job novo).
- Casos conhecidos de `falhou`: Modal demorando mais de 10 min na separação; arquivo
  inválido; preset `bateria`.

## 8. Download do MIDI

- Cada `midi_url` (um por item de `midis`) é uma URL **pré-assinada do MinIO, válida por 15 minutos**.
- **Não alterar a URL** (host, caminho ou query): a assinatura cobre o host; testado,
  trocar `localhost` por `127.0.0.1` dá `403`.
- **Não persistir as `midi_url`.** Guardar só o `job_id` e, a cada clique em "baixar",
  chamar `GET /result` de novo para obter uma URL nova. Se der `403` no download, é expiração.
- Responde `Content-Type: application/octet-stream`. Os arquivos se chamam `<stem>.mid` (`piano.mid`, `vocals.mid`…).
- Download por link (`<a href>` / `window.location`) funciona sem configuração extra.
  O atributo `download` do `<a>` é **ignorado em origem cruzada**, então o nome sugerido
  será o do arquivo (`piano.mid`…). Para nomear (ex.: pelo nome da música + stem), usar `fetch` → `Blob`
  (funciona: o MinIO tem CORS).
- Cada MIDI tem uma trilha, com o instrumento do stem (piano: *Acoustic Grand Piano*) e o tempo
  gravado no cabeçalho. Todos os MIDIs de um mesmo job compartilham o mesmo BPM, então abrem alinhados
  se importados juntos num DAW.

## 9. Metadados

- `bpm` (número decimal) e `tonalidade` são **estimativas automáticas** e podem errar.
  Em dois testes da mesma música deram 90,7 e 136,0 BPM (razão 3:2). Exibir como
  "estimado" e não usar como verdade, nem como dado de entrada para outra lógica.
- `tonalidade.modo` é `"maior"` ou `"menor"`; `confianca` vai de 0 a 1. Em presets de
  mais de um stem, a tonalidade é a do **primeiro stem**.
- `resumo_validacao.<stem>`: `aceitas` (notas no MIDI final) e `descartadas` (removidas
  por serem muito curtas/fracas). Informativo.

## 10. Limites e ausências conhecidas (não tratar como erro do frontend)

| Item | Estado |
|---|---|
| Tamanho máximo | 32 MiB por requisição |
| Formatos | só `.mp3` e `.wav`, decididos pela extensão |
| Autenticação / usuário dono do job | não existe |
| Rate limit | não existe |
| Listagem / histórico de jobs | não existe |
| Cancelar / tentar de novo | não existe |
| Progresso percentual, SSE, WebSocket | não existe |
| Erros em JSON | não: erros são texto puro, decidir pelo **código HTTP** |
| Validação do conteúdo do áudio no upload | não: falha só na etapa `separacao` |

## 11. Exemplos

```ts
// Upload — nunca setar Content-Type manualmente
const form = new FormData();
form.append("audio", file);
form.append("preset", "piano");
form.append("sanitizar", String(sanitizar)); // "true" | "false"
form.append("dereverb", String(dereverb));

const res = await fetch(`${API}/upload-file`, { method: "POST", body: form });
if (!res.ok) throw new Error(await res.text()); // corpo de erro é texto
const { job_id } = await res.json();

// Polling
async function acompanhar(jobId: string) {
  for (;;) {
    const r = await fetch(`${API}/result?id=${encodeURIComponent(jobId)}`);
    if (r.ok) {
      const job = await r.json();
      if (job.status === "concluido" || job.status === "falhou") return job;
    } else if (r.status === 404 || r.status === 400) {
      throw new Error(await r.text());   // job inexistente: parar
    }                                    // 5xx/rede: tentar de novo
    await new Promise((ok) => setTimeout(ok, 7000));
  }
}
```

## 12. Checklist de aceite

- [ ] Envia `audio` + `preset` explícito + `sanitizar` e `dereverb` como `"true"/"false"`.
- [ ] Valida `.mp3`/`.wav` e tamanho (≤ 30 MB) antes do upload.
- [ ] Botão de envio desabilitado enquanto a requisição está em curso.
- [ ] Preset `bateria` não aparece; presets não testados sinalizados como experimentais.
- [ ] Erros tratados pelo **código HTTP**, corpo lido como texto.
- [ ] Polling a cada 5–10 s, para em `concluido`/`falhou`, com *backoff* em erro transitório.
- [ ] `na_fila` exibido como "processando", sem ETA.
- [ ] `job_id` persistido; acompanhamento retomado ao recarregar a página.
- [ ] Lê `midis` e mostra um download por stem (não depende de `midi_url`).
- [ ] URLs de MIDI nunca guardadas nem alteradas; novas a cada download.
- [ ] `bpm`/`tonalidade` rotulados como estimados.
- [ ] Login/cadastro atrás de *feature flag* (rotas devolvem `501`).
- [ ] Base URL configurável; sem CORS no backend, usa proxy/mesma origem.

## 13. Pendências do backend que afetam o frontend

Não são tarefas do frontend, mas o contrato acima muda quando forem resolvidas:

1. **CORS** na API (seção 3).
2. **Rejeitar `bateria` com `400`** em vez de aceitar e falhar no fim.
3. **Status `separando`** separado de `na_fila`, e/ou progresso.
4. **Autenticação** (`/auth/*`) e vínculo job ↔ usuário; listagem de jobs.
5. **Limite de upload** coerente com WAV (hoje ~3 min de áudio sem compressão).
6. **Erros em JSON** (código + mensagem) em vez de texto puro.
7. **`MINIO_PUBLIC_ENDPOINT`** definido em produção.
