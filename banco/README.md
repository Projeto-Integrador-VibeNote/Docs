# Banco de dados do Notefy

PostgreSQL no Supabase. Login e senha ficam no Supabase Auth (`auth.users`). Áudio, stems e MIDI ficam no MinIO; o banco guarda só `bucket` + `object_key`. SQL completo: [`schema.sql`](schema.sql).

## Diagrama ER

```mermaid
erDiagram
    AUTH_USERS ||--|| PROFILES : "tem"
    PLANS ||--o{ PROFILES : "define limites"
    PROFILES ||--o{ FOLLOWS : "segue"
    PROFILES ||--o{ FOLLOWS : "é seguido"
    PROFILES |o--o{ SONGS : "cadastrou"
    PROFILES ||--o{ UPLOADS : "envia"
    SONGS |o--o{ UPLOADS : "identifica"
    UPLOADS ||--o{ TRANSCRIPTION_JOBS : "processado em"
    TRANSCRIPTION_JOBS ||--o{ JOB_STEMS : "separa"
    TRANSCRIPTION_JOBS ||--o{ MIDI_VERSIONS : "gera"
    MIDI_VERSIONS |o--o{ MIDI_VERSIONS : "editada de"
    MIDI_VERSIONS ||--|{ MIDI_FILES : "contém"
    MIDI_VERSIONS ||--o| PUBLICATIONS : "publicada como"
    SONGS ||--o{ PUBLICATIONS : "de"
    PROFILES ||--o{ PUBLICATIONS : "publica"
    PROFILES ||--o{ LIKES : "curte"
    PUBLICATIONS ||--o{ LIKES : "recebe"
    PROFILES ||--o{ FAVORITES : "salva"
    PUBLICATIONS ||--o{ FAVORITES : "salva em"
    PROFILES ||--o{ CREDIT_TRANSACTIONS : "movimenta"
    TRANSCRIPTION_JOBS |o--o{ CREDIT_TRANSACTIONS : "cobra ou estorna"
```

`tier_costs` é uma tabela de apoio, sem relacionamentos.

## Tabelas

| Tabela | Para que serve |
|---|---|
| `plans` | Franquia de créditos de cada plano e se renova por dia ou por mês. |
| `tier_costs` | Custo de cada tipo de transcrição (normal 2, premium 5). |
| `profiles` | Dados do app sobre o usuário: nome, papel, plano, créditos extras, tema, suspensão. Criado por gatilho no cadastro. |
| `follows` | Quem segue quem. Não permite seguir a si mesmo. |
| `songs` | A obra (título + artista, únicos sem diferenciar maiúsculas). Compartilhada entre usuários. |
| `uploads` | Áudio original enviado: dono, referência no MinIO, tamanho, duração. |
| `transcription_jobs` | Uma execução do pipeline: preset, tier, status, BPM e tom **desta execução**, erro, cobrança e estorno. O `id` é o `job_id` das filas. |
| `job_stems` | Faixas separadas de um job; `deleted_at` marca as que o transcritor já apagou. |
| `midi_versions` | Versão de MIDI: a original do pipeline (uma por job) ou uma edição salva. |
| `midi_files` | Arquivos de uma versão (o preset voz e piano gera dois). |
| `publications` | Versão publicada. Despublicar e remover por moderação são marcações, sem apagar curtidas. |
| `likes` | Curtida (contagem social). |
| `favorites` | Coleção pessoal de salvos. Separada da curtida, como pedido. |
| `credit_transactions` | Histórico de créditos, da franquia e extras. Os extras só mudam por aqui; por origem, um job tem no máximo um débito e um estorno. |

## Bibliotecas (consultas, não tabelas)

- **Privada:** jobs do usuário.
- **Minhas publicações:** `publications` do usuário.
- **Pública:** `publications` sem `unpublished_at` e sem `removed_at`, de autores não suspensos.
- **Favoritos:** `favorites` do usuário, só das publicações visíveis.

## Regras que o banco garante

Curtida e favorito sem duplicata; não seguir a si mesmo; saldo nunca negativo; débito e estorno únicos por job; uma versão original por job; ninguém cria job sobre upload alheio nem publica versão alheia. RLS ligada sem policies: só o `core-api` acessa os dados.

## Regras que ficam no `core-api`

- Débito: trava a linha do perfil (`SELECT ... FOR UPDATE`), calcula o que resta da franquia na janela atual (franquia + soma dos lançamentos `allowance` daquela janela), consome a franquia e depois os extras. Job e lançamentos na mesma transação.
- Janela: dia ou mês corrente no fuso `America/Sao_Paulo` (configurável). O estorno volta para a janela do débito.
- Publicar exige música (título) no upload e job `done`.
- Ao excluir job ou usuário, apagar os objetos no MinIO.

## Decisões aprovadas

| Plano | Créditos | Renovação |
|---|---|---|
| Gratuito | 10 | por dia |
| Plano 100, 200 e 500 | 100, 200 e 500 | por mês |

Normal custa 2 créditos e premium (MT3) custa 5: no gratuito, 5 transcrições normais ou 2 premium por dia. A franquia não acumula. O admin pode conceder créditos extras, que não expiram.

1. Os mesmos custos valem para todos os planos.
2. **Excluir um usuário apaga tudo dele**, inclusive publicações e histórico de créditos. Para auditoria, o admin pode suspender.
3. **Despublicar preserva curtidas e favoritos**; republicar a mesma versão os traz de volta.
4. **Excluir uma transcrição apaga as publicações** feitas a partir dela.
