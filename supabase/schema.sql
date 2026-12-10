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

-- ============================================================
-- Dados brutos das planilhas "Índices Operacionais"
-- Cada arquivo importado vira 1 linha em importacoes e
-- 1 linha por equipamento em indices_operacionais (todas as colunas).
-- ============================================================

create table if not exists public.importacoes (
  id              bigint generated always as identity primary key,
  arquivo         text not null,
  periodo_inicio  timestamp not null,             -- linha 4: "PERÍODO DE 08/12/2026 12:00:00 ..."
  periodo_fim     timestamp,
  gerado_em       timestamp,                      -- "DATA E HORA" do relatório
  dia_painel      date not null,                  -- dia do painel (18h às 18h)
  hora_slot       smallint not null check (hora_slot between 0 and 23), -- 0 = 18:00 ... 23 = 17:00
  total_equip     int,
  total_utilizados int,
  importado_em    timestamptz not null default now(),
  importado_por   uuid default auth.uid(),
  importado_email text default (auth.jwt() ->> 'email')
);
create index if not exists importacoes_periodo_idx on public.importacoes (periodo_inicio);

create table if not exists public.indices_operacionais (
  periodo_inicio  timestamp not null,
  tag             text not null,                  -- coluna B, como veio ("EH - 38")
  tag_norm        text not null,                  -- sem espaços/hífen ("EH38"), usada no vínculo
  importacao_id   bigint references public.importacoes(id) on delete set null,
  dia_painel      date not null,
  hora_slot       smallint not null,
  data            date,                           -- A  Data
  frota           text,                           -- C  Frota
  proprietario    text,                           -- D  Proprietário (CRM / U&M)
  setor           text,                           -- E  Setor do Equipamento
  classificacao   text,                           -- F  Classificação
  tipo            text,                           -- G  Tipo
  hc numeric, hm numeric, ho numeric, ht numeric, hna numeric,   -- H..L horas
  df numeric, uf numeric, ro numeric,                            -- M..O %
  pd numeric,                                     -- P  Produção (t) -> usada no painel
  ph numeric,                                     -- Q  Produtividade (t/h)
  atualizado_em   timestamptz not null default now(),
  primary key (periodo_inicio, tag_norm)          -- reimportar a mesma hora substitui
);
create index if not exists indices_dia_idx on public.indices_operacionais (dia_painel, hora_slot);

alter table public.importacoes          enable row level security;
alter table public.indices_operacionais enable row level security;

drop policy if exists "logados leem" on public.importacoes;
drop policy if exists "logados registram" on public.importacoes;
create policy "logados leem" on public.importacoes for select to authenticated using (true);
create policy "logados registram" on public.importacoes for insert to authenticated with check (importado_por = auth.uid());

drop policy if exists "logados leem" on public.indices_operacionais;
drop policy if exists "logados gravam" on public.indices_operacionais;
create policy "logados leem" on public.indices_operacionais for select to authenticated using (true);
create policy "logados gravam" on public.indices_operacionais for all to authenticated using (true) with check (true);

-- Permissões de tabela para usuários logados (as regras de RLS acima continuam valendo)
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.escavadeiras, public.metas, public.producao, public.justificativas, public.importacoes, public.indices_operacionais to authenticated;
grant select, insert on public.historico to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- Carga média por modelo de caminhão (histórico de valores, não retroativo)
create table if not exists public.cargas_medias (
  frota       text primary key,                 -- modelo, ex.: FMX540
  ev          jsonb not null default '[]',      -- [{t, v}] v = toneladas por carga (0 = ignorado)
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);
alter table public.cargas_medias enable row level security;
drop policy if exists "logados leem" on public.cargas_medias;
drop policy if exists "logados gravam" on public.cargas_medias;
create policy "logados leem" on public.cargas_medias for select to authenticated using (true);
create policy "logados gravam" on public.cargas_medias for all to authenticated using (true) with check (true);
grant select, insert, update on public.cargas_medias to authenticated;
alter publication supabase_realtime add table public.cargas_medias;
