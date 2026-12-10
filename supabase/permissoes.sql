-- =====================================================================
-- Usuários e permissões (por usuário, marcando cada permissão)
-- Rode inteiro no SQL Editor do Supabase. Pode rodar de novo sem problema.
-- Permissões: planilhas, producao, justificativas, cadastros, carga_media, usuarios
-- =====================================================================

-- 0) Tabela de carga média (caso ainda não tenha rodado)
create table if not exists public.cargas_medias (
  frota text primary key, ev jsonb not null default '[]',
  updated_at timestamptz not null default now(), updated_by uuid default auth.uid()
);
alter table public.cargas_medias enable row level security;
grant select, insert, update on public.cargas_medias to authenticated;

-- 1) Perfis: 1 linha por usuário do Supabase Auth
create table if not exists public.perfis (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  email       text,
  nome        text,
  login       text unique,
  status      text not null default 'pendente' check (status in ('ativo','pendente','bloqueado')),
  permissoes  text[] not null default '{}',
  criado_em   timestamptz not null default now(),
  alterado_em timestamptz not null default now()
);

-- 2) Funções usadas nas regras
create or replace function public.ativo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select status = 'ativo' from public.perfis where user_id = auth.uid()), false)
$$;
create or replace function public.tem_perm(p text) returns boolean
language sql stable security definer set search_path = public as $$
  -- permissão de EDIÇÃO: 'area:w'
  select coalesce((select status = 'ativo' and (p || ':w') = any(permissoes) from public.perfis where user_id = auth.uid()), false)
$$;
create or replace function public.pode_ler(p text) returns boolean
language sql stable security definer set search_path = public as $$
  -- permissão de LEITURA: 'area:r' ou 'area:w'
  select coalesce((select status = 'ativo' and ((p || ':r') = any(permissoes) or (p || ':w') = any(permissoes)) from public.perfis where user_id = auth.uid()), false)
$$;
grant execute on function public.pode_ler(text) to authenticated;
-- permite entrar com o "login" no lugar do e-mail
create or replace function public.email_por_login(l text) returns text
language sql stable security definer set search_path = public as $$
  select email from public.perfis where lower(login) = lower(trim(l)) limit 1
$$;
grant execute on function public.ativo(), public.tem_perm(text) to authenticated;
grant execute on function public.email_por_login(text) to anon, authenticated;

-- 3) Todo usuário novo entra como "pendente" (sem acesso) até alguém com a permissão "usuarios" liberar
create or replace function public.novo_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.perfis (user_id, email, nome, login)
  values (new.id, new.email, new.raw_user_meta_data->>'nome', nullif(new.raw_user_meta_data->>'login',''))
  on conflict do nothing;
  return new;
end $$;
drop trigger if exists ao_criar_usuario on auth.users;
create trigger ao_criar_usuario after insert on auth.users
  for each row execute function public.novo_perfil();

insert into public.perfis (user_id, email)
  select id, email from auth.users
  on conflict do nothing;

-- 4) Regras de acesso
alter table public.perfis enable row level security;
drop policy if exists "ver perfis" on public.perfis;
drop policy if exists "gerenciar perfis" on public.perfis;
create policy "ver perfis" on public.perfis for select to authenticated
  using (user_id = auth.uid() or public.pode_ler('usuarios'));
create policy "gerenciar perfis" on public.perfis for update to authenticated
  using (public.tem_perm('usuarios')) with check (public.tem_perm('usuarios'));
grant select, update on public.perfis to authenticated;

do $$
declare t text;
begin
  -- leitura: qualquer usuário ativo
  foreach t in array array['escavadeiras','metas','producao','justificativas','historico',
                           'importacoes','indices_operacionais','cargas_medias'] loop
    execute format('drop policy if exists "logados leem" on public.%I', t);
    execute format('drop policy if exists "ativos leem" on public.%I', t);
    execute format('create policy "ativos leem" on public.%I for select to authenticated using (public.ativo())', t);
    execute format('drop policy if exists "logados gravam" on public.%I', t);
    execute format('drop policy if exists "permissao grava" on public.%I', t);
  end loop;
end $$;

create policy "permissao grava" on public.escavadeiras for all to authenticated
  using (public.tem_perm('cadastros')) with check (public.tem_perm('cadastros'));
create policy "permissao grava" on public.metas for all to authenticated
  using (public.tem_perm('cadastros')) with check (public.tem_perm('cadastros'));
create policy "permissao grava" on public.cargas_medias for all to authenticated
  using (public.tem_perm('carga_media')) with check (public.tem_perm('carga_media'));
create policy "permissao grava" on public.producao for all to authenticated
  using (public.tem_perm('painel') or public.tem_perm('planilhas'))
  with check (public.tem_perm('painel') or public.tem_perm('planilhas'));
create policy "permissao grava" on public.justificativas for all to authenticated
  using (public.tem_perm('justificativas')) with check (public.tem_perm('justificativas'));
create policy "permissao grava" on public.indices_operacionais for all to authenticated
  using (public.tem_perm('planilhas')) with check (public.tem_perm('planilhas'));

drop policy if exists "logados registram" on public.importacoes;
drop policy if exists "permissao registra" on public.importacoes;
create policy "permissao registra" on public.importacoes for insert to authenticated
  with check (importado_por = auth.uid() and public.tem_perm('planilhas'));

drop policy if exists "logados registram" on public.historico;
drop policy if exists "ativos registram" on public.historico;
create policy "ativos registram" on public.historico for insert to authenticated
  with check (autor = auth.uid() and public.ativo());

-- 5) Primeiro administrador: acesso total
update public.perfis
   set status = 'ativo',
       permissoes = array['painel:w','planilhas:w','justificativas:w','cadastros:w','carga_media:w','usuarios:w','historico:r'],
       alterado_em = now()
 where lower(email) = lower('matheusemariacecilia@gmail.com');
