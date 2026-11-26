-- Notefy: esquema inicial (RASCUNHO para revisão; ainda não é migração).
-- Alvo: PostgreSQL do Supabase. Arquivos ficam no MinIO; aqui só bucket + key.

create extension if not exists pg_trgm with schema extensions;

-- ---------------------------------------------------------------- planos
-- Cada plano dá uma franquia de créditos que renova por dia ou por mês (não acumula).
create table public.plans (
    id               text primary key,
    name             text not null,
    credit_allowance integer not null check (credit_allowance >= 0),
    allowance_period text    not null check (allowance_period in ('day', 'month')),
    sort_order       integer not null default 0
);

-- Custo em créditos de cada tipo de transcrição (configurável).
create table public.tier_costs (
    tier text primary key check (tier in ('normal', 'premium')),
    cost integer not null check (cost >= 0)
);

insert into public.plans (id, name, credit_allowance, allowance_period, sort_order) values
    ('free', 'Gratuito',  10,  'day',   0),
    ('p100', 'Plano 100', 100, 'month', 1),
    ('p200', 'Plano 200', 200, 'month', 2),
    ('p500', 'Plano 500', 500, 'month', 3);
insert into public.tier_costs (tier, cost) values ('normal', 2), ('premium', 5);

-- ---------------------------------------------------------------- usuários
create table public.profiles (
    id             uuid primary key references auth.users (id) on delete cascade,
    display_name   text not null check (char_length(display_name) between 1 and 60),
    role           text not null default 'user' check (role in ('user', 'admin')),
    plan_id        text not null default 'free' references public.plans (id),
    credit_balance integer not null default 0 check (credit_balance >= 0),  -- créditos extras, não expiram
    theme          text,
    suspended_at   timestamptz,
    created_at     timestamptz not null default now(),
    updated_at     timestamptz not null default now()
);

create table public.follows (
    follower_id uuid not null references public.profiles (id) on delete cascade,
    followed_id uuid not null references public.profiles (id) on delete cascade,
    created_at  timestamptz not null default now(),
    primary key (follower_id, followed_id),
    check (follower_id <> followed_id)
);
create index follows_followed_idx on public.follows (followed_id);

-- ---------------------------------------------------------------- músicas e uploads
create table public.songs (
    id         uuid primary key default gen_random_uuid(),
    title      text not null check (char_length(title) between 1 and 200),
    artist     text not null default '' check (char_length(artist) <= 200),
    created_by uuid references public.profiles (id) on delete set null,
    created_at timestamptz not null default now()
);
create unique index songs_title_artist_uq on public.songs (lower(title), lower(artist));
create index songs_title_trgm_idx on public.songs using gin (title extensions.gin_trgm_ops);
create index songs_artist_trgm_idx on public.songs using gin (artist extensions.gin_trgm_ops);

create table public.uploads (
    id                uuid primary key default gen_random_uuid(),
    owner_id          uuid not null references public.profiles (id) on delete cascade,
    song_id           uuid references public.songs (id) on delete set null,
    original_filename text not null,
    bucket            text not null,
    object_key        text not null,
    size_bytes        bigint not null check (size_bytes > 0),
    duration_seconds  numeric(10, 3) check (duration_seconds > 0),
    created_at        timestamptz not null default now(),
    unique (bucket, object_key),
    unique (id, owner_id)
);
create index uploads_owner_idx on public.uploads (owner_id, created_at desc);
create index uploads_song_idx on public.uploads (song_id);

-- ---------------------------------------------------------------- jobs
create table public.transcription_jobs (
    id                 uuid primary key default gen_random_uuid(),
    upload_id          uuid not null,
    owner_id           uuid not null references public.profiles (id) on delete cascade,
    preset             text not null check (preset in ('piano', 'voz', 'voz_piano', 'instrumental', 'guitarra', 'bateria')),
    tier               text not null default 'normal' check (tier in ('normal', 'premium')),
    status             text not null default 'pending'
                       check (status in ('pending', 'separating', 'transcribing', 'done', 'error')),
    sanitize           boolean not null default false,
    dereverb           boolean not null default false,
    failed_stage       text check (failed_stage in ('upload', 'separation', 'transcription')),
    error_message      text,
    -- estimativas DESTA execução (não pertencem à música)
    bpm                numeric(6, 2) check (bpm > 0),
    musical_key        text,
    musical_mode       text,
    key_confidence     numeric(4, 3) check (key_confidence between -1 and 1),
    validation_summary jsonb,
    -- cobrança
    credits_charged    integer not null default 0 check (credits_charged >= 0),
    refunded_at        timestamptz,
    created_at         timestamptz not null default now(),
    updated_at         timestamptz not null default now(),
    finished_at        timestamptz,
    foreign key (upload_id, owner_id) references public.uploads (id, owner_id) on delete cascade,
    unique (id, owner_id)
);
create index jobs_owner_idx on public.transcription_jobs (owner_id, created_at desc);
create index jobs_upload_idx on public.transcription_jobs (upload_id);
create index jobs_running_idx on public.transcription_jobs (updated_at) where status not in ('done', 'error');

create table public.job_stems (
    job_id     uuid not null references public.transcription_jobs (id) on delete cascade,
    stem       text not null,
    bucket     text not null,
    object_key text not null,
    deleted_at timestamptz,          -- o transcritor apaga o stem após o sucesso
    primary key (job_id, stem),
    unique (bucket, object_key)
);

-- ---------------------------------------------------------------- versões de MIDI
create table public.midi_versions (
    id         uuid primary key default gen_random_uuid(),
    job_id     uuid not null,
    owner_id   uuid not null,
    parent_id  uuid references public.midi_versions (id) on delete set null,
    source     text not null check (source in ('pipeline', 'edit')),
    label      text check (char_length(label) <= 100),
    created_at timestamptz not null default now(),
    foreign key (job_id, owner_id) references public.transcription_jobs (id, owner_id) on delete cascade,
    unique (id, owner_id)
);
create index midi_versions_job_idx on public.midi_versions (job_id, created_at desc);
-- no máximo uma versão original por job (evento repetido não duplica)
create unique index midi_versions_pipeline_uq on public.midi_versions (job_id) where source = 'pipeline';

create table public.midi_files (
    version_id uuid not null references public.midi_versions (id) on delete cascade,
    stem       text not null,        -- 'Piano', 'Vocals'... ou 'all' para MIDI multifaixa editado
    bucket     text not null,
    object_key text not null,
    note_count integer check (note_count >= 0),
    primary key (version_id, stem),
    unique (bucket, object_key)
);

-- ---------------------------------------------------------------- publicações e social
create table public.publications (
    id             uuid primary key default gen_random_uuid(),
    version_id     uuid not null unique,
    owner_id       uuid not null references public.profiles (id) on delete cascade,
    song_id        uuid not null references public.songs (id) on delete restrict,
    description    text check (char_length(description) <= 1000),
    published_at   timestamptz not null default now(),
    unpublished_at timestamptz,      -- despublicada pelo autor (mantém curtidas)
    removed_at     timestamptz,      -- removida por moderação
    removed_by     uuid references public.profiles (id) on delete set null,
    foreign key (version_id, owner_id) references public.midi_versions (id, owner_id) on delete cascade
);
create index publications_feed_idx on public.publications (published_at desc, id)
    where unpublished_at is null and removed_at is null;
create index publications_owner_idx on public.publications (owner_id, published_at desc);
create index publications_song_idx on public.publications (song_id);

create table public.likes (
    user_id        uuid not null references public.profiles (id) on delete cascade,
    publication_id uuid not null references public.publications (id) on delete cascade,
    created_at     timestamptz not null default now(),
    primary key (user_id, publication_id)
);
create index likes_publication_idx on public.likes (publication_id);

create table public.favorites (
    user_id        uuid not null references public.profiles (id) on delete cascade,
    publication_id uuid not null references public.publications (id) on delete cascade,
    created_at     timestamptz not null default now(),
    primary key (user_id, publication_id)
);
create index favorites_user_idx on public.favorites (user_id, created_at desc);
create index favorites_publication_idx on public.favorites (publication_id);

-- ---------------------------------------------------------------- créditos
create table public.credit_transactions (
    id            bigint generated always as identity primary key,
    user_id       uuid not null references public.profiles (id) on delete cascade,
    bucket        text not null check (bucket in ('allowance', 'balance')),  -- franquia do plano ou extras
    -- só para 'allowance': a qual janela o lançamento pertence (o estorno copia a do débito)
    period        text check (period in ('day', 'month')),
    period_start  date,
    amount        integer not null check (amount <> 0),
    reason        text not null check (reason in ('job_debit', 'job_refund', 'admin_grant', 'admin_adjust')),
    job_id        uuid references public.transcription_jobs (id) on delete set null,
    actor_id      uuid references public.profiles (id) on delete set null,
    note          text,
    balance_after integer,           -- preenchido pelo gatilho
    created_at    timestamptz not null default now(),
    check ((reason = 'job_debit' and amount < 0) or reason <> 'job_debit'),
    check ((reason = 'job_refund' and amount > 0) or reason <> 'job_refund'),
    check ((bucket = 'allowance') = (period is not null)),
    check ((bucket = 'allowance') = (period_start is not null)),
    check (bucket = 'balance' or reason in ('job_debit', 'job_refund'))
);
create index credit_tx_allowance_idx on public.credit_transactions (user_id, period, period_start)
    where bucket = 'allowance';
create index credit_tx_user_idx on public.credit_transactions (user_id, created_at desc);
-- por origem, um job é debitado uma vez e estornado no máximo uma vez
create unique index credit_tx_job_reason_uq on public.credit_transactions (job_id, reason, bucket) where job_id is not null;

-- O saldo só muda por movimentação; o CHECK de profiles impede saldo negativo.
create function public.apply_credit_transaction() returns trigger
language plpgsql set search_path = '' as $$
begin
    if new.bucket = 'balance' then
        update public.profiles
           set credit_balance = credit_balance + new.amount, updated_at = now()
         where id = new.user_id
        returning credit_balance into new.balance_after;
    else
        new.balance_after := null;
    end if;
    return new;
end $$;

create trigger credit_transactions_apply
    before insert on public.credit_transactions
    for each row execute function public.apply_credit_transaction();

-- Perfil criado junto com o usuário do Supabase Auth. O papel NUNCA vem dos metadados.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    insert into public.profiles (id, display_name)
    values (new.id, left(coalesce(nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
                                  nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
                                  'Usuário'), 60));
    return new;
end $$;

create trigger on_auth_user_created
    after insert on auth.users
    for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------- acesso
-- RLS ligada e sem policies: a API pública do Supabase (anon/authenticated) não lê
-- nem escreve. Só o core-api acessa, pela conexão direta (dono das tabelas).
alter table public.plans               enable row level security;
alter table public.tier_costs          enable row level security;
alter table public.profiles            enable row level security;
alter table public.follows             enable row level security;
alter table public.songs               enable row level security;
alter table public.uploads             enable row level security;
alter table public.transcription_jobs  enable row level security;
alter table public.job_stems           enable row level security;
alter table public.midi_versions       enable row level security;
alter table public.midi_files          enable row level security;
alter table public.publications        enable row level security;
alter table public.likes               enable row level security;
alter table public.favorites           enable row level security;
alter table public.credit_transactions enable row level security;

revoke all on all tables in schema public from anon, authenticated;
revoke execute on function public.apply_credit_transaction() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
