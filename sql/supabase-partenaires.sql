-- =====================================================================
--  Team LC Sport : accès club partenaire + espace admin des commandes
--  À lancer dans Supabase (projet Team LC Sport) › SQL Editor : coller tout › Run.
--  Relançable sans risque : rien n'est supprimé, les mots de passe sont gardés.
--  À la fin s'affichent le mot de passe admin provisoire et la clé du script Google.
-- =====================================================================
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- ---------- Tables ----------
create table if not exists tlc_config (key text primary key, value text);

create table if not exists tlc_fournisseurs (
  id   bigint generated always as identity primary key,
  nom  text not null unique,
  site text                                   -- adresse du site de commande
);

create table if not exists tlc_articles (
  id             bigint generated always as identity primary key,
  nom            text not null,
  description    text,
  image          text,
  fournisseur_id bigint references tlc_fournisseurs(id) on delete set null,
  reference      text,                        -- référence chez le fournisseur
  tailles        jsonb not null default '[]', -- ["S","M",…] dans l'ordre d'affichage
  couleurs       jsonb not null default '[]', -- [{"nom":"Marine","code":"55"},…]
  actif          boolean not null default true
);

create table if not exists tlc_clubs (
  id          bigint generated always as identity primary key,
  identifiant text not null unique,
  nom         text not null,
  contact     text,
  email       text,
  tel         text,
  mdp_hash    text,
  actif       boolean not null default true,
  derniere_connexion timestamptz
);

-- Articles du partenariat de chaque club
create table if not exists tlc_club_articles (
  club_id    bigint not null references tlc_clubs(id) on delete cascade,
  article_id bigint not null references tlc_articles(id) on delete cascade,
  prix       numeric(10,2),                   -- prix partenaire, vide = non affiché
  couleurs   jsonb,                           -- noms des couleurs proposées, vide = toutes
  marquage   text,                            -- « Logo cœur + sponsor dos »
  prix_nom   numeric(10,2),                   -- prénom / nom : supplément (0 = inclus), vide = non proposé
  prix_num   numeric(10,2),                   -- initiales / numéro : idem
  image      text,                            -- photo de l'article aux couleurs du club, sinon photo de l'article
  primary key (club_id, article_id)
);

create table if not exists tlc_commandes (
  id          bigint generated always as identity primary key,
  club_id     bigint not null references tlc_clubs(id),
  cree_le     timestamptz not null default now(),
  commentaire text
);

create table if not exists tlc_lignes (
  id          bigint generated always as identity primary key,
  commande_id bigint not null references tlc_commandes(id) on delete cascade,
  article_id  bigint references tlc_articles(id),
  nom         text not null,
  marquage    text,
  couleur     text,
  taille      text,
  quantite    int not null check (quantite between 1 and 1000),
  perso_nom   text,
  perso_num   text,
  pour        text,                           -- licencié à qui l'article est destiné
  prix        numeric(10,2),                  -- prix unitaire, personnalisation comprise
  statut      text not null default 'recue' check (statut in ('recue','validee','commandee','preparee','livree','annulee')),
  statut_le   timestamptz not null default now()
);
create index if not exists tlc_lignes_cmd on tlc_lignes(commande_id);
create index if not exists tlc_lignes_statut on tlc_lignes(statut);

create table if not exists tlc_sessions (
  jeton_hash text primary key,                -- seule l'empreinte du jeton est gardée
  club_id    bigint references tlc_clubs(id) on delete cascade,   -- vide = admin
  expire_le  timestamptz not null
);
create table if not exists tlc_essais (qui text, le timestamptz not null default now());

create table if not exists tlc_mails (
  id        bigint generated always as identity primary key,
  a         text not null,
  sujet     text not null,
  texte     text not null,
  cree_le   timestamptz not null default now(),
  envoye_le timestamptz,
  essais    int not null default 0,
  erreur    text
);

do $$ declare t text; begin
  foreach t in array array['tlc_config','tlc_fournisseurs','tlc_articles','tlc_clubs','tlc_club_articles','tlc_commandes','tlc_lignes','tlc_sessions','tlc_essais','tlc_mails'] loop
    execute format('alter table %I enable row level security', t);
    execute format('revoke all on %I from anon, authenticated', t);
  end loop;
end $$;

-- ---------- Outils ----------
create or replace function tlc_code(n int) returns text
language sql volatile set search_path = public, extensions as $$
  select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789', 1 + get_byte(gen_random_bytes(1), 0) % 31, 1), '') from generate_series(1, n);
$$;

create or replace function tlc_h(t text) returns text
language sql immutable set search_path = public, extensions as $$ select encode(digest(coalesce(t, ''), 'sha256'), 'hex') $$;

create or replace function tlc_txt(t text, n int) returns text
language sql immutable as $$ select nullif(left(trim(coalesce(t, '')), n), '') $$;

create or replace function tlc_num(t text) returns numeric
language sql immutable as $$ select nullif(replace(trim(coalesce(t, '')), ',', '.'), '')::numeric $$;

create or replace function tlc_session(p_club bigint) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare j text := encode(gen_random_bytes(24), 'hex');
begin
  delete from tlc_sessions where expire_le < now();
  insert into tlc_sessions values (tlc_h(j), p_club, now() + case when p_club is null then interval '30 days' else interval '90 days' end);
  return j;
end $$;

create or replace function tlc_bloque(p_qui text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  delete from tlc_essais where le < now() - interval '15 minutes';
  return (select count(*) from tlc_essais where qui = p_qui) >= 8 or (select count(*) from tlc_essais) >= 60;
end $$;

create or replace function tlc_club(p_jeton text) returns bigint
language plpgsql stable security definer set search_path = public as $$
declare c bigint;
begin
  select s.club_id into c from tlc_sessions s join tlc_clubs k on k.id = s.club_id
   where s.jeton_hash = tlc_h(p_jeton) and s.expire_le > now() and k.actif;
  if c is null then raise exception 'Session expirée : reconnectez-vous'; end if;
  return c;
end $$;

create or replace function tlc_admin(p_jeton text) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from tlc_sessions where jeton_hash = tlc_h(p_jeton) and club_id is null and expire_le > now()) then
    raise exception 'Session expirée : reconnectez-vous';
  end if;
end $$;

create or replace function tlc_lignes_json(p_cmd bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(l) - 'commande_id' order by l.id), '[]') from tlc_lignes l where l.commande_id = p_cmd;
$$;

-- ---------- Club ----------
create or replace function tlc_login(p_identifiant text, p_mdp text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare k tlc_clubs; i text := lower(trim(coalesce(p_identifiant, '')));
begin
  if tlc_bloque('club:' || i) then return jsonb_build_object('erreur', 'Trop d''essais : réessayez dans un quart d''heure.'); end if;
  select * into k from tlc_clubs where identifiant = i and actif;
  if k.id is null or k.mdp_hash is null or k.mdp_hash <> crypt(coalesce(p_mdp, ''), k.mdp_hash) then
    insert into tlc_essais (qui) values ('club:' || i);     -- pas d'exception : elle annulerait l'enregistrement
    return jsonb_build_object('erreur', 'Identifiant ou mot de passe incorrect.');
  end if;
  update tlc_clubs set derniere_connexion = now() where id = k.id;
  return jsonb_build_object('jeton', tlc_session(k.id));
end $$;

create or replace function tlc_logout(p_jeton text) returns void
language sql security definer set search_path = public as $$ delete from tlc_sessions where jeton_hash = tlc_h(p_jeton) $$;

create or replace function tlc_club_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare c bigint := tlc_club(p_jeton);
begin
  return jsonb_build_object(
    'club', (select jsonb_build_object('id', id, 'nom', nom) from tlc_clubs where id = c),
    'articles', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'nom', a.nom, 'description', a.description,
        'image', coalesce(x.image, a.image), 'tailles', a.tailles, 'prix', x.prix, 'marquage', x.marquage, 'prix_nom', x.prix_nom, 'prix_num', x.prix_num,
        'couleurs', (select coalesce(jsonb_agg(e->>'nom' order by n), '[]') from jsonb_array_elements(a.couleurs) with ordinality q(e, n)
                      where x.couleurs is null or x.couleurs ? (e->>'nom'))) order by a.nom, a.id), '[]')
      from tlc_club_articles x join tlc_articles a on a.id = x.article_id where x.club_id = c and a.actif),
    'commandes', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'cree_le', k.cree_le, 'commentaire', k.commentaire,
        'lignes', tlc_lignes_json(k.id)) order by k.id desc), '[]')
      from tlc_commandes k where k.club_id = c and k.cree_le > now() - interval '18 months'));
end $$;

create or replace function tlc_club_commander(p_jeton text, p_lignes jsonb, p_commentaire text) returns bigint
language plpgsql security definer set search_path = public as $$
declare c bigint := tlc_club(p_jeton); cid bigint; l jsonb; a tlc_articles; x tlc_club_articles; q int; tot int := 0;
        co text; ta text; pn text; pu text;
begin
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then raise exception 'Votre commande est vide.'; end if;
  if jsonb_array_length(p_lignes) > 500 then raise exception 'Commande trop longue : faites-la en plusieurs fois.'; end if;
  if (select count(*) from tlc_commandes where club_id = c and cree_le > now() - interval '1 day') >= 20 then
    raise exception 'Trop de commandes aujourd''hui : contactez Team LC Sport.';
  end if;
  insert into tlc_commandes (club_id, commentaire) values (c, tlc_txt(p_commentaire, 1000)) returning id into cid;
  for l in select * from jsonb_array_elements(p_lignes) loop
    a := null; x := null;
    select * into x from tlc_club_articles where club_id = c and article_id = (l->>'article_id')::bigint;
    select * into a from tlc_articles where id = x.article_id and actif;
    if a.id is null then raise exception 'Un article n''est plus disponible : rechargez la page.'; end if;
    q := (l->>'quantite')::int; co := tlc_txt(l->>'couleur', 80); ta := tlc_txt(l->>'taille', 40);
    pn := tlc_txt(l->>'perso_nom', 40); pu := tlc_txt(l->>'perso_num', 10);
    if q is null or q < 1 or q > 1000 then raise exception 'Quantité incorrecte pour « % ».', a.nom; end if;
    if jsonb_array_length(a.couleurs) > 0 and not exists (select 1 from jsonb_array_elements(a.couleurs) e
        where e->>'nom' = co and (x.couleurs is null or x.couleurs ? co)) then raise exception 'Choisissez une couleur disponible pour « % ».', a.nom; end if;
    if jsonb_array_length(a.tailles) > 0 and not coalesce(a.tailles ? ta, false) then raise exception 'Choisissez une taille disponible pour « % ».', a.nom; end if;
    if (pn is not null and x.prix_nom is null) or (pu is not null and x.prix_num is null) then
      raise exception 'Cette personnalisation n''est pas proposée pour « % ».', a.nom; end if;
    insert into tlc_lignes (commande_id, article_id, nom, marquage, couleur, taille, quantite, perso_nom, perso_num, pour, prix)
    values (cid, a.id, a.nom, x.marquage, co, ta, q, pn, pu, tlc_txt(l->>'pour', 60),
            x.prix + case when pn is null then 0 else x.prix_nom end + case when pu is null then 0 else x.prix_num end);
    tot := tot + q;
  end loop;
  insert into tlc_mails (a, sujet, texte)
  select value, 'Nouvelle commande – ' || k.nom,
         'Nouvelle commande n° ' || cid || ' de ' || k.nom || ' : ' || tot || case when tot > 1 then ' articles.' else ' article.' end
         || E'\n\nConnecte-toi à l''espace admin pour la voir :\nhttps://teamlcsport.fr/admin/'
    from tlc_config, tlc_clubs k where key = 'mail_admin' and coalesce(value, '') <> '' and k.id = c;
  return cid;
end $$;

-- Le club peut annuler une commande tant qu'aucun article n'a été validé
create or replace function tlc_club_annuler(p_jeton text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare c bigint := tlc_club(p_jeton);
begin
  perform 1 from tlc_commandes where id = p_id and club_id = c for update;
  if not found then raise exception 'Commande introuvable.'; end if;
  perform 1 from tlc_lignes where commande_id = p_id for update;
  if exists (select 1 from tlc_lignes where commande_id = p_id and statut not in ('recue', 'annulee')) then
    raise exception 'Cette commande est déjà validée : contactez Team LC Sport.'; end if;
  update tlc_lignes set statut = 'annulee', statut_le = now() where commande_id = p_id and statut = 'recue';
end $$;

create or replace function tlc_club_mdp(p_jeton text, p_ancien text, p_nouveau text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare c bigint := tlc_club(p_jeton);
begin
  if not exists (select 1 from tlc_clubs where id = c and mdp_hash = crypt(coalesce(p_ancien, ''), mdp_hash)) then raise exception 'Mot de passe actuel incorrect.'; end if;
  if length(coalesce(p_nouveau, '')) < 8 then raise exception 'Le nouveau mot de passe doit faire au moins 8 caractères.'; end if;
  update tlc_clubs set mdp_hash = crypt(p_nouveau, gen_salt('bf')) where id = c;
  delete from tlc_sessions where club_id = c and jeton_hash <> tlc_h(p_jeton);
end $$;

-- ---------- Admin ----------
create or replace function tlc_admin_login(p_mdp text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
begin
  if tlc_bloque('admin') then return jsonb_build_object('erreur', 'Trop d''essais : réessaie dans un quart d''heure.'); end if;
  if not exists (select 1 from tlc_config where key = 'admin_hash' and value = crypt(coalesce(p_mdp, ''), value)) then
    insert into tlc_essais (qui) values ('admin');
    return jsonb_build_object('erreur', 'Mot de passe incorrect.');
  end if;
  return jsonb_build_object('jeton', tlc_session(null));
end $$;

create or replace function tlc_admin_get(p_jeton text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform tlc_admin(p_jeton);
  return jsonb_build_object(
    'mail_admin', (select value from tlc_config where key = 'mail_admin'),
    'provisoire', exists (select 1 from tlc_config where key = 'admin_provisoire'),
    'mails_erreur', (select count(*) from tlc_mails where envoye_le is null and (essais >= 5 or cree_le < now() - interval '1 hour')),
    'fournisseurs', (select coalesce(jsonb_agg(to_jsonb(f) order by f.nom), '[]') from tlc_fournisseurs f),
    'articles', (select coalesce(jsonb_agg(to_jsonb(a) order by a.actif desc, a.nom, a.id), '[]') from tlc_articles a),
    'clubs', (select coalesce(jsonb_agg(to_jsonb(k) - 'mdp_hash' || jsonb_build_object('acces', k.mdp_hash is not null,
        'articles', (select coalesce(jsonb_agg(to_jsonb(x) - 'club_id'), '[]') from tlc_club_articles x where x.club_id = k.id)) order by k.actif desc, k.nom), '[]') from tlc_clubs k),
    'commandes', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'club_id', c.club_id, 'cree_le', c.cree_le, 'commentaire', c.commentaire,
        'lignes', tlc_lignes_json(c.id)) order by c.id desc), '[]') from tlc_commandes c
      where c.cree_le > now() - interval '18 months'
         or exists (select 1 from tlc_lignes l where l.commande_id = c.id and l.statut not in ('livree', 'annulee'))));
end $$;

create or replace function tlc_admin_statut(p_jeton text, p_ids bigint[], p_statut text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform tlc_admin(p_jeton);
  update tlc_lignes set statut = p_statut, statut_le = now() where id = any(p_ids) and statut <> p_statut;
end $$;

create or replace function tlc_image(t text) returns text
language plpgsql immutable as $$
begin
  if coalesce(t, '') = '' then return null; end if;
  if length(t) > 600000 or t !~ '^(data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+|/img/[A-Za-z0-9_.-]+)$' then raise exception 'Photo non acceptée.'; end if;
  return t;
end $$;

create or replace function tlc_admin_fournisseur(p_jeton text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare i bigint := nullif(p->>'id', '')::bigint; n text := tlc_txt(p->>'nom', 80); s text := tlc_txt(p->>'site', 300);
begin
  perform tlc_admin(p_jeton);
  if coalesce((p->>'supprimer')::boolean, false) then delete from tlc_fournisseurs where id = i; return; end if;
  if n is null then raise exception 'Nom du fournisseur obligatoire.'; end if;
  if s is not null and s !~* '^https?://' then s := 'https://' || s; end if;
  if i is null then insert into tlc_fournisseurs (nom, site) values (n, s);
  else update tlc_fournisseurs set nom = n, site = s where id = i; end if;
exception when unique_violation then raise exception 'Ce fournisseur existe déjà.';
end $$;

create or replace function tlc_admin_article(p_jeton text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint := nullif(p->>'id', '')::bigint; n text := tlc_txt(p->>'nom', 120);
begin
  perform tlc_admin(p_jeton);
  if n is null then raise exception 'Nom de l''article obligatoire.'; end if;
  if i is null then insert into tlc_articles (nom) values (n) returning id into i; end if;
  update tlc_articles set nom = n, description = tlc_txt(p->>'description', 300), image = tlc_image(p->>'image'),
    fournisseur_id = nullif(p->>'fournisseur_id', '')::bigint, reference = tlc_txt(p->>'reference', 80),
    tailles = coalesce(p->'tailles', '[]'), couleurs = coalesce(p->'couleurs', '[]'), actif = coalesce((p->>'actif')::boolean, true)
   where id = i;
  return i;
end $$;

create or replace function tlc_admin_club(p_jeton text, p jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare i bigint := nullif(p->>'id', '')::bigint; n text := tlc_txt(p->>'nom', 120); d text := lower(tlc_txt(p->>'identifiant', 40));
begin
  perform tlc_admin(p_jeton);
  if n is null then raise exception 'Nom du club obligatoire.'; end if;
  if d is null or d !~ '^[a-z0-9._-]{3,40}$' then raise exception 'Identifiant : 3 caractères au moins, lettres sans accent, chiffres, point ou tiret.'; end if;
  if i is null then insert into tlc_clubs (nom, identifiant) values (n, d) returning id into i; end if;
  update tlc_clubs set nom = n, identifiant = d, contact = tlc_txt(p->>'contact', 120), email = tlc_txt(p->>'email', 200),
    tel = tlc_txt(p->>'tel', 40), actif = coalesce((p->>'actif')::boolean, true) where id = i;
  return i;
exception when unique_violation then raise exception 'Cet identifiant est déjà utilisé.';
end $$;

-- Nouveau mot de passe du club, renvoyé une seule fois
create or replace function tlc_admin_club_mdp(p_jeton text, p_id bigint) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare m text := tlc_code(4) || '-' || tlc_code(4);
begin
  perform tlc_admin(p_jeton);
  update tlc_clubs set mdp_hash = crypt(m, gen_salt('bf')) where id = p_id;
  if not found then raise exception 'Club introuvable.'; end if;
  delete from tlc_sessions where club_id = p_id;
  return m;
end $$;

create or replace function tlc_admin_club_article(p_jeton text, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare c bigint := (p->>'club_id')::bigint; a bigint := (p->>'article_id')::bigint; pr numeric := tlc_num(p->>'prix');
        pn numeric := tlc_num(p->>'prix_nom'); pu numeric := tlc_num(p->>'prix_num');
begin
  perform tlc_admin(p_jeton);
  if coalesce((p->>'supprimer')::boolean, false) then delete from tlc_club_articles where club_id = c and article_id = a; return; end if;
  if least(pr, pn, pu) < 0 then raise exception 'Prix incorrect.'; end if;
  insert into tlc_club_articles (club_id, article_id) values (c, a) on conflict do nothing;
  update tlc_club_articles set prix = pr, prix_nom = pn, prix_num = pu, marquage = tlc_txt(p->>'marquage', 200), image = tlc_image(p->>'image'),
    couleurs = case when jsonb_typeof(p->'couleurs') = 'array' then p->'couleurs' end
   where club_id = c and article_id = a;
end $$;

create or replace function tlc_admin_reglages(p_jeton text, p_mail text, p_ancien text, p_nouveau text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  perform tlc_admin(p_jeton);
  if p_mail is not null then update tlc_config set value = trim(p_mail) where key = 'mail_admin'; end if;
  if p_nouveau is not null then
    if not exists (select 1 from tlc_config where key = 'admin_hash' and value = crypt(coalesce(p_ancien, ''), value)) then raise exception 'Mot de passe actuel incorrect.'; end if;
    if length(p_nouveau) < 10 then raise exception 'Le nouveau mot de passe doit faire au moins 10 caractères.'; end if;
    update tlc_config set value = crypt(p_nouveau, gen_salt('bf')) where key = 'admin_hash';
    delete from tlc_config where key = 'admin_provisoire';
    delete from tlc_sessions where club_id is null and jeton_hash <> tlc_h(p_jeton);
  end if;
end $$;

-- ---------- Mails (lus toutes les 5 minutes par le script Google) ----------
create or replace function tlc_mail_lot(p_cle text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from tlc_config where key = 'mail_cle' and value = p_cle) then raise exception 'Accès refusé'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'a', a, 'sujet', sujet, 'texte', texte) order by id), '[]')
            from (select * from tlc_mails where envoye_le is null and essais < 5 order by id limit 20) m);
end $$;

create or replace function tlc_mail_fait(p_cle text, p_id bigint, p_erreur text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from tlc_config where key = 'mail_cle' and value = p_cle) then raise exception 'Accès refusé'; end if;
  if coalesce(p_erreur, '') = '' then update tlc_mails set envoye_le = now(), erreur = null where id = p_id;
  else update tlc_mails set essais = essais + 1, erreur = left(p_erreur, 500) where id = p_id; end if;
end $$;

-- ---------- Droits : seules les fonctions listées sont appelables depuis le site ----------
do $$ declare f record; begin
  for f in select p.oid::regprocedure as s, p.proname as n from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'tlc\_%' loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.s);
    if f.n in ('tlc_login','tlc_logout','tlc_club_get','tlc_club_commander','tlc_club_annuler','tlc_club_mdp','tlc_admin_login','tlc_admin_get',
      'tlc_admin_statut','tlc_admin_fournisseur','tlc_admin_article','tlc_admin_club','tlc_admin_club_mdp','tlc_admin_club_article','tlc_admin_reglages',
      'tlc_mail_lot','tlc_mail_fait') then
      execute format('grant execute on function %s to anon', f.s);
    end if;
  end loop;
end $$;

-- ---------- Premier lancement ----------
do $$ declare m text; begin
  if not exists (select 1 from tlc_config where key = 'admin_hash') then
    m := tlc_code(5) || '-' || tlc_code(5);
    insert into tlc_config values ('admin_provisoire', m), ('admin_hash', extensions.crypt(m, extensions.gen_salt('bf')));
  end if;
  insert into tlc_config values ('mail_admin', 'teamlcsport@gmail.com'), ('mail_cle', tlc_code(32)) on conflict (key) do nothing;
  if not exists (select 1 from tlc_articles) then
    insert into tlc_articles (nom, description, image, tailles) values
      ('T-shirt', '100 % coton', '/img/beagle.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('T-shirt sport', 'Polyester technique', '/img/bahrain.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Polo', 'Coton', '/img/austral.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Polo sport', 'Polyester technique, bicolore', '/img/montmelo.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Sweat à capuche', 'Coton', '/img/urban.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Veste zippée à capuche', 'Coton', '/img/montblanc.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Survêtement', 'Polyester · veste + pantalon', '/img/evans.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Pantalon jogging', 'Coton', '/img/adelpho.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Short de sport', 'Polyester technique', '/img/player.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Shorty femme', 'Coupe ajustée', '/img/nelly.jpg', '["XS","S","M","L","XL","XXL"]'),
      ('Sac à dos', 'Poche avant zippée', '/img/marabu.jpg', '[]');
  end if;
end $$;

select 'Mot de passe admin provisoire' as quoi, coalesce((select value from tlc_config where key = 'admin_provisoire'), '(déjà changé)') as valeur
union all select 'Clé du script Google (MAIL_CLE)', value from tlc_config where key = 'mail_cle';
