-- NORMARÉ / ABRIGO SST — Supabase (PostgreSQL)
-- Execute este arquivo uma vez no SQL Editor do projeto.
-- Não altera outras tabelas nem apaga visitas. Use nomes normare_ exclusivos.
begin;

create table if not exists public.normare_membros (
  user_id uuid primary key references auth.users(id) on delete cascade,
  ativo boolean not null default true,
  nome_equipe text,
  criado_em timestamptz not null default now()
);

create table if not exists public.normare_visitas (
  codigo text primary key check (codigo ~ '^VIS-[0-9]{4}-[0-9]{4}$'),
  status text not null default 'Coleta concluída'
    check (status in ('Coleta concluída','Em revisão','Validada')),
  dados jsonb not null check (
    jsonb_typeof(dados) = 'object'
    and coalesce(dados->>'participacao', '') = 'Sim'
    and not (dados ? 'codigo' or dados ? 'status' or dados ? '_version')
    and (not (dados ? 'evidence') or jsonb_typeof(dados->'evidence') = 'array')
  ),
  criado_por uuid default auth.uid() references auth.users(id) on delete set null,
  atualizado_por uuid default auth.uid() references auth.users(id) on delete set null,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  versao bigint not null default 1 check (versao > 0)
);

comment on table public.normare_visitas is
  'Uma visita por código; os campos das nove seções e evidências catalogadas são gravados em dados (JSONB).';
comment on table public.normare_membros is
  'Lista de permissão da equipe, mantida pelo administrador no SQL Editor.';

create index if not exists normare_visitas_status_idx on public.normare_visitas(status);
create index if not exists normare_visitas_criado_em_idx on public.normare_visitas(criado_em desc);
create index if not exists normare_visitas_dados_data_idx on public.normare_visitas ((dados->>'data'));
create index if not exists normare_visitas_dados_localidade_idx on public.normare_visitas ((dados->>'localidade'));

-- Metadados e versão são atualizados no servidor, não no navegador.
create or replace function public.normare_atualizar_visita()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.atualizado_em := now();
  new.atualizado_por := auth.uid();
  new.versao := old.versao + 1;
  return new;
end;
$$;

drop trigger if exists normare_atualizar_visita_trigger on public.normare_visitas;
create trigger normare_atualizar_visita_trigger
  before update of status, dados on public.normare_visitas
  for each row execute function public.normare_atualizar_visita();
revoke all on function public.normare_atualizar_visita() from public, anon, authenticated;

-- Nenhum acesso anônimo. Usuários autenticados não podem cadastrar membros
-- nem elevar as próprias permissões.
alter table public.normare_membros enable row level security;
alter table public.normare_visitas enable row level security;
revoke all privileges on table public.normare_membros, public.normare_visitas
  from public, anon, authenticated;

grant select on public.normare_membros to authenticated;
grant select, delete on public.normare_visitas to authenticated;
grant insert (codigo, status, dados) on public.normare_visitas to authenticated;
grant update (status, dados) on public.normare_visitas to authenticated;

drop policy if exists normare_membro_ve_a_si on public.normare_membros;
create policy normare_membro_ve_a_si on public.normare_membros
  for select to authenticated
  using (user_id = (select auth.uid()));

-- Cada pessoa autorizada trabalha com a coleção compartilhada da equipe.
-- Um usuário autenticado, mas não aprovado, não acessa nenhuma visita.
drop policy if exists normare_equipe_le_visitas on public.normare_visitas;
create policy normare_equipe_le_visitas on public.normare_visitas
  for select to authenticated
  using (exists (
    select 1 from public.normare_membros as m
    where m.user_id = (select auth.uid()) and m.ativo
  ));

drop policy if exists normare_equipe_cria_visitas on public.normare_visitas;
create policy normare_equipe_cria_visitas on public.normare_visitas
  for insert to authenticated
  with check (
    criado_por = (select auth.uid()) and
    exists (
      select 1 from public.normare_membros as m
      where m.user_id = (select auth.uid()) and m.ativo
    )
  );

drop policy if exists normare_equipe_edita_visitas on public.normare_visitas;
create policy normare_equipe_edita_visitas on public.normare_visitas
  for update to authenticated
  using (exists (
    select 1 from public.normare_membros as m
    where m.user_id = (select auth.uid()) and m.ativo
  ))
  with check (exists (
    select 1 from public.normare_membros as m
    where m.user_id = (select auth.uid()) and m.ativo
  ));

drop policy if exists normare_equipe_exclui_visitas on public.normare_visitas;
create policy normare_equipe_exclui_visitas on public.normare_visitas
  for delete to authenticated
  using (exists (
    select 1 from public.normare_membros as m
    where m.user_id = (select auth.uid()) and m.ativo
  ));

commit;

-- Depois de criar um usuário em Authentication > Users, copie o UUID
-- e execute SEPARADAMENTE (troque o exemplo pelo UUID real):
--
-- insert into public.normare_membros (user_id, nome_equipe, ativo)
-- values ('00000000-0000-0000-0000-000000000000', 'Nome da equipe', true)
-- on conflict (user_id) do update
-- set ativo = true, nome_equipe = excluded.nome_equipe;
--
-- Para remover o acesso de alguém sem excluir pesquisas:
-- update public.normare_membros set ativo = false
-- where user_id = '00000000-0000-0000-0000-000000000000';
