-- Painel de Produtividade de Escavadeiras — estrutura do banco
-- Cole tudo no Supabase: SQL Editor → New query → Run. Pode rodar de novo sem problema.

create table if not exists public.escavadeiras (
  id          text primary key,
  name        text not null,
  color       text not null,
  grupo       text not null check (grupo in ('excavadoras','sany')),
  active      boolean not null default true,
  base        boolean not null default false,
  ord         bigint not null default 0,
  ev          jsonb not null default '[]',      -- histórico: [{t, active, group}]
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);

create table if not exists public.metas (
  grupo       text primary key check (grupo in ('excavadoras','sany')),
  ev          jsonb not null default '[]',      -- histórico: [{t, v}]
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);

create table if not exists public.producao (
  dia         date not null,                    -- dia do painel (18h do dia anterior até 18h)
  grupo       text not null check (grupo in ('excavadoras','sany')),
  valores     jsonb not null default '{}',      -- {"EH 38": {"18": 190, ...}}
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid(),
  primary key (dia, grupo)
);

create table if not exists public.justificativas (
  dia         date not null,
  grupo       text not null check (grupo in ('excavadoras','sany')),
  itens       jsonb not null default '{}',      -- {"4": "texto", ...}
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid(),
  primary key (dia, grupo)
);

create table if not exists public.historico (
  id          bigint generated always as identity primary key,
  t           timestamptz not null default now(),
  autor       uuid default auth.uid(),
  autor_email text default (auth.jwt() ->> 'email'),
  tipo        text not null,
  texto       text not null,
  ref         jsonb
);
create index if not exists historico_t_idx on public.historico (t desc);

-- Segurança: só usuários logados leem e gravam; o histórico não pode ser editado nem apagado.
alter table public.escavadeiras   enable row level security;
alter table public.metas          enable row level security;
alter table public.producao       enable row level security;
alter table public.justificativas enable row level security;
alter table public.historico      enable row level security;

do $$
declare t text;
begin
  foreach t in array array['escavadeiras','metas','producao','justificativas'] loop
    execute format('drop policy if exists "logados leem" on public.%I', t);
    execute format('drop policy if exists "logados gravam" on public.%I', t);
    execute format('create policy "logados leem" on public.%I for select to authenticated using (true)', t);
    execute format('create policy "logados gravam" on public.%I for all to authenticated using (true) with check (true)', t);
  end loop;
end $$;

drop policy if exists "logados leem" on public.historico;
drop policy if exists "logados registram" on public.historico;
create policy "logados leem" on public.historico for select to authenticated using (true);
create policy "logados registram" on public.historico for insert to authenticated with check (autor = auth.uid());

-- Atualização em tempo real para quem está com o painel aberto
do $$
declare t text;
begin
  foreach t in array array['escavadeiras','metas','producao','justificativas','historico'] loop
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
