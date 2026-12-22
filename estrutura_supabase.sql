-- =====================================================================
--  Pesquisa Monster · Conveniências — estrutura do banco (Supabase)
--  Rode tudo de uma vez no SQL Editor do projeto.
--  As tabelas ficam fechadas (RLS sem políticas): só as funções abaixo,
--  que conferem o código, leem ou gravam.
-- =====================================================================

create table if not exists public.monster_config (
  chave text primary key,
  valor text not null
);
create table if not exists public.monster_clientes (
  cod bigint primary key,
  dados jsonb not null
);
create table if not exists public.monster_pesquisas (
  cod bigint primary key,
  dados jsonb not null,
  atualizado timestamptz not null default now()
);
alter table public.monster_config enable row level security;
alter table public.monster_clientes enable row level security;
alter table public.monster_pesquisas enable row level security;

-- códigos: 'acesso' (time de campo) e 'admin' (carregar base / Excel)
insert into public.monster_config(chave, valor) values
  ('acesso', '__ACESSO__'),
  ('admin',  '__ADMIN__')
on conflict (chave) do update set valor = excluded.valor;

create or replace function public.monster_ok(p_token text, p_nivel text default 'acesso')
returns boolean language sql stable security definer set search_path = public as $$
  select exists(
    select 1 from monster_config
    where valor = p_token and (chave = p_nivel or chave = 'admin')
  );
$$;
revoke all on function public.monster_ok(text, text) from public, anon, authenticated;

-- lista de clientes (time de campo)
create or replace function public.monster_clientes_ler(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not monster_ok(p_token) then raise exception 'Código de acesso inválido.'; end if;
  return coalesce((select jsonb_agg(dados order by cod) from monster_clientes), '[]'::jsonb);
end $$;

-- carrega a base (admin); p_inicio = true apaga a base anterior
create or replace function public.monster_clientes_carregar(p_token text, p_dados jsonb, p_inicio boolean)
returns integer language plpgsql volatile security definer set search_path = public as $$
declare n integer;
begin
  if not monster_ok(p_token, 'admin') then raise exception 'Chave de administrador inválida.'; end if;
  if p_inicio then delete from monster_clientes where true; end if;
  insert into monster_clientes(cod, dados)
    select (x->>'c')::bigint, x from jsonb_array_elements(p_dados) x
  on conflict (cod) do update set dados = excluded.dados;
  get diagnostics n = row_count;
  return n;
end $$;

-- pesquisas
create or replace function public.monster_pesquisas_ler(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not monster_ok(p_token) then raise exception 'Código de acesso inválido.'; end if;
  return coalesce((select jsonb_agg(dados) from monster_pesquisas), '[]'::jsonb);
end $$;

create or replace function public.monster_pesquisa_salvar(p_token text, p_cod bigint, p_dados jsonb)
returns timestamptz language plpgsql volatile security definer set search_path = public as $$
declare t timestamptz := now();
begin
  if not monster_ok(p_token) then raise exception 'Código de acesso inválido.'; end if;
  if not exists(select 1 from monster_clientes where cod = p_cod) then raise exception 'Cliente % não está na base.', p_cod; end if;
  insert into monster_pesquisas(cod, dados, atualizado)
    values (p_cod, p_dados || jsonb_build_object('cod', p_cod, 'at', to_char(t at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"')), t)
  on conflict (cod) do update set dados = excluded.dados, atualizado = t;
  return t;
end $$;

create or replace function public.monster_pesquisa_apagar(p_token text, p_cod bigint)
returns void language plpgsql volatile security definer set search_path = public as $$
begin
  if not monster_ok(p_token, 'admin') then raise exception 'Chave de administrador inválida.'; end if;
  delete from monster_pesquisas where cod = p_cod;
end $$;

-- exportação para o Excel: texto "OK\n" + tabela separada por TAB
create or replace function public.monster_exportar(p_token text)
returns text language plpgsql stable security definer set search_path = public as $$
declare
  qk text[] := array['scan','queda','monster','gelado','ruptura','preco','concorrente','mix'];
  ql text[] := array['Tem Scantech','Em queda vs média do ano','Trabalha com Monster','Monster gelado','Ruptura de sabor','Precificado','Concorrente com mais espaço','Aceita ampliar mix'];
  sk int[]  := array[2051,3080,3427,2054,2522,2649,2876,3533,3182,3690,3575,3078,3174,3252,2750,3385,2878,3615,3663];
  sn text[] := array['Monster Energy 473ml','Monster Energy 269ml','Monster Energy Zero 473ml','Monster Ultra 473ml','Monster Absolut Zero 473ml','Monster Ultraviolet 473ml','Monster Ice Pêssego 473ml','Monster Peachy Keen 473ml','Monster Melancia 473ml','Monster Morango 473ml','Monster Fiesta 473ml','Monster Manga Loco 473ml','Monster Manga Loco 269ml','Monster Khaotic 473ml','Monster Paradise 473ml','Monster Pipeline 473ml','Monster Punch 473ml','Monster Rio 473ml','Monster Rossi 473ml'];
  cab text; corpo text; i int;
begin
  if not monster_ok(p_token, 'admin') then raise exception 'Chave de administrador inválida.'; end if;
  cab := 'Cód. Cliente (PV)'||E'\t'||'Nome Fantasia'||E'\t'||'Razão Social'||E'\t'||'Cidade'||E'\t'||'Endereço'||E'\t'||
         'Gerência'||E'\t'||'Nome G.C'||E'\t'||'Supervisor'||E'\t'||'Nome Supervisor'||E'\t'||'Consultor'||E'\t'||'Rota'||E'\t'||'Dia de Visita'||E'\t'||
         'Dist. Autódromo (km)'||E'\t'||'Scantech (base)'||E'\t'||'Status Share Scantech'||E'\t'||'Share jan-nov %'||E'\t'||'Share set-nov %'||E'\t'||
         'Venda média jan-nov (cx)'||E'\t'||'Venda média set-nov (cx)'||E'\t'||'Var. Venda %';
  for i in 1..array_length(qk,1) loop cab := cab||E'\t'||ql[i]||E'\t'||'Obs '||ql[i]; end loop;
  cab := cab||E'\t'||'Qtd. Sabores'||E'\t'||'Obs Sabores';
  for i in 1..array_length(sk,1) loop cab := cab||E'\t'||sn[i]; end loop;
  cab := cab||E'\t'||'Observação geral'||E'\t'||'Data da pesquisa';

  select string_agg(linha, E'\n' order by atualizado desc) into corpo from (
    select p.atualizado,
      concat_ws(E'\t',
        p.cod::text, monster_txt(c.dados->>'n'), monster_txt(c.dados->>'rz'), monster_txt(c.dados->>'ci'), monster_txt(c.dados->>'e'),
        monster_txt(c.dados->>'gc'), monster_txt(c.dados->>'gn'), monster_txt(c.dados->>'sv'), monster_txt(c.dados->>'sn'), monster_txt(c.dados->>'cn'), monster_txt(c.dados->>'ro'), monster_txt(c.dados->>'dv'),
        coalesce(c.dados->>'da',''), case when (c.dados->>'sc')='1' then 'SIM' else 'NÃO' end, monster_txt(c.dados->>'ss'),
        coalesce(c.dados->>'sa',''), coalesce(c.dados->>'sn3',''),
        coalesce(c.dados->>'va',''), coalesce(c.dados->>'vt',''), coalesce(c.dados->>'vv',''),
        (select string_agg(
            case p.dados->'resp'->>k when 'S' then 'Sim' when 'N' then 'Não' else '' end
            ||E'\t'||monster_txt(p.dados->'obs'->>k), E'\t' order by o) from unnest(qk) with ordinality u(k,o)),
        coalesce(p.dados->>'nsab','0'), monster_txt(p.dados->'obs'->>'sabores'),
        (select string_agg(case when p.dados->'sab' @> to_jsonb(s) then '1' else '0' end, E'\t' order by o) from unnest(sk) with ordinality u(s,o)),
        monster_txt(p.dados->>'obsg'),
        to_char(p.atualizado at time zone 'America/Sao_Paulo','DD/MM/YYYY HH24:MI')
      ) as linha
    from monster_pesquisas p left join monster_clientes c on c.cod = p.cod
  ) t;
  return 'OK'||E'\n'||cab||coalesce(E'\n'||corpo,'');
end $$;

-- limpa tabs e quebras de linha de um texto
create or replace function public.monster_txt(s text) returns text language sql immutable as $$
  select coalesce(regexp_replace(s, E'[\\t\\r\\n]+', ' ', 'g'), '');
$$;

grant execute on function public.monster_clientes_ler(text) to anon;
grant execute on function public.monster_clientes_carregar(text, jsonb, boolean) to anon;
grant execute on function public.monster_pesquisas_ler(text) to anon;
grant execute on function public.monster_pesquisa_salvar(text, bigint, jsonb) to anon;
grant execute on function public.monster_pesquisa_apagar(text, bigint) to anon;
grant execute on function public.monster_exportar(text) to anon;
