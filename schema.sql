-- =====================================================================
-- NOTERA — өгөгдлийн сангийн схем (v2)
-- Supabase Dashboard → SQL Editor → New query → бүхэлд нь буулгаад Run дарна.
-- Энэ скрипт олон удаа ажиллуулахад аюулгүй (idempotent).
-- Хэрэв өмнө нь v1 схемийг ажиллуулсан бол ЭХЛЭЭД 00_reset_v1.sql-ийг ажиллуул.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Хуучин policy-уудыг цэвэрлэх (дахин ажиллуулахад зөрчил гаргахгүй)
-- ---------------------------------------------------------------------
do $$
declare r record;
begin
  for r in
    select policyname, tablename from pg_policies
    where schemaname = 'public'
      and tablename in (
        'profiles','note_kinds','books','user_books','notes','note_sheets','note_images',
        'quotations','comments','comment_anchors','friendships','reactions','book_circles',
        'circle_members','author_letters','reading_activity','annual_reports','notifications'
      )
  loop
    execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 1. Хэрэглэгчийн профайл
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Уншигч',
  avatar_url text,
  bio text,
  created_at timestamptz not null default now()
);
alter table public.profiles add column if not exists updated_at timestamptz not null default now();
alter table public.profiles drop constraint if exists profiles_display_name_len;
alter table public.profiles add constraint profiles_display_name_len
  check (char_length(btrim(display_name)) between 1 and 60);
alter table public.profiles drop constraint if exists profiles_avatar_url_ok;
alter table public.profiles add constraint profiles_avatar_url_ok
  check (avatar_url is null or avatar_url like '%/storage/v1/object/public/avatars/%');
alter table public.profiles drop constraint if exists profiles_bio_len;
alter table public.profiles add constraint profiles_bio_len
  check (bio is null or char_length(bio) <= 400);

-- Шинэ хэрэглэгч бүртгүүлэхэд профайл автоматаар үүснэ.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    left(coalesce(nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''), 'Уншигч'), 60)
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- Схем суухаас өмнө бүртгүүлсэн хэрэглэгчдэд профайл нөхөж үүсгэнэ.
insert into public.profiles (id, display_name)
select u.id, left(coalesce(nullif(btrim(u.raw_user_meta_data ->> 'display_name'), ''), 'Уншигч'), 60)
from auth.users u
on conflict (id) do nothing;

-- ---------------------------------------------------------------------
-- 2. Тэмдэглэлийн төрлүүд (дараа нь мөр нэмж өргөтгөнө)
-- ---------------------------------------------------------------------
create table if not exists public.note_kinds (
  key text primary key,
  label_mn text not null,
  sort_order int not null default 0
);
insert into public.note_kinds (key, label_mn, sort_order) values
  ('quote',      'Эшлэл',                10),
  ('essay',      'Бяцхан эсээ',          20),
  ('reflection', 'Эргэцүүлэл',           30),
  ('idea',       'Шинэ санаа',           40),
  ('insight',    'Ойлгож ухаарсан зүйл', 50),
  ('experiment', 'Туршиж үзэх зүйл',     60),
  ('learned',    'Сурсан зүйл',          70),
  ('gratitude',  'Талархал',             80),
  ('other',      'Бусад',                90)
on conflict (key) do update set label_mn = excluded.label_mn, sort_order = excluded.sort_order;

-- ---------------------------------------------------------------------
-- 3. Номын нэгдсэн каталог (нэг ном — нэг мөр, олон хэрэглэгч уншина)
-- ---------------------------------------------------------------------
create table if not exists public.books (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 1 and 300),
  author text check (author is null or char_length(author) <= 200),
  isbn text,
  cover_url text,
  publisher text,
  published_year int check (published_year is null or published_year between 1 and 2200),
  title_key text generated always as (lower(btrim(title))) stored,
  author_key text generated always as (lower(btrim(coalesce(author, '')))) stored,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  constraint books_title_author_unique unique (title_key, author_key)
);
create unique index if not exists books_isbn_unique on public.books (isbn) where isbn is not null;

-- Ном нэмэх: байвал олж, байхгүй бол үүсгэнэ (давхардахгүй).
create or replace function public.find_or_create_book(
  p_title text, p_author text, p_cover_url text default null
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_title text := btrim(coalesce(p_title, ''));
  v_author text := nullif(btrim(coalesce(p_author, '')), '');
  v_cover text := case when p_cover_url like '%/storage/v1/object/public/covers/%' then p_cover_url else null end;
begin
  if auth.uid() is null then
    raise exception 'Нэвтэрсэн байх шаардлагатай.';
  end if;
  if v_title = '' then
    raise exception 'Номын нэр хоосон байна.';
  end if;

  select id into v_id from public.books
  where title_key = lower(v_title) and author_key = lower(coalesce(v_author, ''));

  if v_id is null then
    insert into public.books (title, author, cover_url, created_by)
    values (v_title, v_author, v_cover, auth.uid())
    on conflict (title_key, author_key) do nothing
    returning id into v_id;

    if v_id is null then
      select id into v_id from public.books
      where title_key = lower(v_title) and author_key = lower(coalesce(v_author, ''));
    end if;
  elsif v_cover is not null then
    update public.books set cover_url = v_cover where id = v_id and cover_url is null;
  end if;

  return v_id;
end;
$$;
revoke all on function public.find_or_create_book(text, text, text) from public, anon;
grant execute on function public.find_or_create_book(text, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 4. Хэрэглэгчийн номын сан (хэн ямар ном, ямар төлөвтэй)
--    Төлөв: unread = Хаалттай ном, reading = Нээлттэй ном, finished = Дуусгасан.
--    "Тэмдэглэлтэй ном" ба "Захидал" дүрс нь тэмдэглэл/захидал байгаагаас
--    автоматаар тодорно (my_library харагдацыг үз).
-- ---------------------------------------------------------------------
create table if not exists public.user_books (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  book_id uuid not null references public.books(id) on delete restrict,
  status text not null default 'reading' check (status in ('unread','reading','finished')),
  started_at date,
  finished_at date,
  created_at timestamptz not null default now(),
  unique (user_id, book_id)
);
create index if not exists user_books_user_idx on public.user_books (user_id, created_at desc);

-- Огноог серверт автоматаар тавина.
create or replace function public.user_books_set_dates()
returns trigger language plpgsql as $$
begin
  if new.status = 'reading' and new.started_at is null then
    new.started_at := current_date;
  end if;
  if new.status = 'finished' then
    if new.started_at is null then new.started_at := current_date; end if;
    if new.finished_at is null then new.finished_at := current_date; end if;
  else
    new.finished_at := null;
  end if;
  return new;
end;
$$;
drop trigger if exists user_books_dates on public.user_books;
create trigger user_books_dates before insert or update of status on public.user_books
for each row execute procedure public.user_books_set_dates();

-- ---------------------------------------------------------------------
-- 5. Нийтийн/найзуудын/хувийн харагдах эрхийн нэг функц
-- ---------------------------------------------------------------------
create table if not exists public.friendships (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references public.profiles(id) on delete cascade,
  addressee_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  constraint no_self_friendship check (requester_id <> addressee_id)
);
-- A→B ба B→A хоёр давхар хүсэлт үүсэхээс сэргийлнэ.
create unique index if not exists friendships_pair_unique
  on public.friendships (least(requester_id, addressee_id), greatest(requester_id, addressee_id));

create or replace function public.can_view_note(p_owner uuid, p_visibility text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select auth.uid() is not null and (
    auth.uid() = p_owner
    or p_visibility = 'public'
    or (p_visibility = 'friends' and exists (
      select 1 from public.friendships f
      where f.status = 'accepted'
        and ((f.requester_id = auth.uid() and f.addressee_id = p_owner)
          or (f.addressee_id = auth.uid() and f.requester_id = p_owner))
    ))
  );
$$;

-- ---------------------------------------------------------------------
-- 6. Тэмдэглэл (пост) ба түүний цаасууд
-- ---------------------------------------------------------------------
create table if not exists public.notes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  book_id uuid references public.books(id) on delete set null,
  page_number int check (page_number is null or page_number between 1 and 99999),
  kind text references public.note_kinds(key) on update cascade on delete set null,
  visibility text not null default 'private' check (visibility in ('private','friends','public')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists notes_user_idx on public.notes (user_id, created_at desc);
create index if not exists notes_book_idx on public.notes (book_id, created_at desc);
create index if not exists notes_public_idx on public.notes (created_at desc) where visibility = 'public';

create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists notes_touch on public.notes;
create trigger notes_touch before update on public.notes
for each row execute procedure public.touch_updated_at();
drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles
for each row execute procedure public.touch_updated_at();

create table if not exists public.note_sheets (
  id uuid primary key default gen_random_uuid(),
  note_id uuid not null references public.notes(id) on delete cascade,
  position smallint not null check (position between 0 and 5),
  role text not null check (role in ('quote','thought')),
  body text not null check (char_length(btrim(body)) between 1 and 8000),
  paper_color text not null default 'yellow'
    check (paper_color in ('cream','pink','yellow','green','blue','purple')),
  unique (note_id, position)
);

create table if not exists public.note_images (
  id uuid primary key default gen_random_uuid(),
  note_id uuid not null references public.notes(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  storage_path text not null unique,
  created_at timestamptz not null default now()
);
create index if not exists note_images_note_idx on public.note_images (note_id);

create table if not exists public.quotations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  book_id uuid references public.books(id) on delete set null,
  note_id uuid not null references public.notes(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 8000),
  page_number int,
  created_at timestamptz not null default now()
);
create index if not exists quotations_user_idx on public.quotations (user_id, created_at desc);

-- ---------------------------------------------------------------------
-- 7. Community (III үе шат) — хүснэгтүүд бэлэн, UI дараа нь холбогдоно
-- ---------------------------------------------------------------------
create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  note_id uuid not null references public.notes(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null default 'share' check (kind in ('agree','encourage','thanks','share')),
  body text not null check (char_length(body) between 1 and 1200),
  created_at timestamptz not null default now()
);
create index if not exists comments_note_idx on public.comments (note_id, created_at);

create table if not exists public.comment_anchors (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid not null unique references public.comments(id) on delete cascade,
  sheet_id uuid not null references public.note_sheets(id) on delete cascade,
  start_offset int not null check (start_offset >= 0),
  end_offset int not null,
  quoted_text text not null,
  constraint anchor_range check (end_offset > start_offset)
);

create table if not exists public.reactions (
  id uuid primary key default gen_random_uuid(),
  note_id uuid not null references public.notes(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null default 'like' check (kind in ('like','agree','encourage','thanks')),
  created_at timestamptz not null default now(),
  unique (note_id, user_id, kind)
);

create table if not exists public.book_circles (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null unique references public.books(id) on delete cascade,
  created_at timestamptz not null default now()
);
create table if not exists public.circle_members (
  circle_id uuid not null references public.book_circles(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (circle_id, user_id)
);

-- ---------------------------------------------------------------------
-- 8. Хувийн өсөлт (IV үе шат)
-- ---------------------------------------------------------------------
create table if not exists public.author_letters (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  book_id uuid not null references public.books(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 20000),
  visibility text not null default 'private' check (visibility in ('private','public')),
  sent_at timestamptz, -- зохиолчид бодитоор илгээсэн огноо (автоматаар илгээхгүй)
  created_at timestamptz not null default now(),
  unique (user_id, book_id)
);

create table if not exists public.reading_activity (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  book_id uuid references public.books(id) on delete set null,
  kind text not null check (kind in ('book_started','note_created','quote_saved','book_finished','letter_written')),
  occurred_on date not null default current_date,
  ref_id uuid,
  created_at timestamptz not null default now()
);
create index if not exists reading_activity_user_day_idx on public.reading_activity (user_id, occurred_on desc);

create table if not exists public.annual_reports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  year int not null check (year between 1900 and 2200),
  understood text,
  changed_mind text,
  learned text,
  summary text,
  visibility text not null default 'private' check (visibility in ('private','public')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, year)
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null,
  payload jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);

-- ---------------------------------------------------------------------
-- 9. Уншлагын үйл ажиллагааг автоматаар бүртгэх (календарь, жилийн тайланд)
-- ---------------------------------------------------------------------
create or replace function public.log_note_activity()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.reading_activity (user_id, book_id, kind, ref_id)
  values (new.user_id, new.book_id, 'note_created', new.id);
  return new;
end;
$$;
drop trigger if exists notes_log_activity on public.notes;
create trigger notes_log_activity after insert on public.notes
for each row execute procedure public.log_note_activity();

create or replace function public.log_quote_activity()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.reading_activity (user_id, book_id, kind, ref_id)
  values (new.user_id, new.book_id, 'quote_saved', new.id);
  return new;
end;
$$;
drop trigger if exists quotations_log_activity on public.quotations;
create trigger quotations_log_activity after insert on public.quotations
for each row execute procedure public.log_quote_activity();

create or replace function public.log_book_activity()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if (tg_op = 'INSERT' or new.status is distinct from old.status) then
    if new.status = 'reading' then
      insert into public.reading_activity (user_id, book_id, kind, ref_id)
      values (new.user_id, new.book_id, 'book_started', new.id);
    elsif new.status = 'finished' then
      insert into public.reading_activity (user_id, book_id, kind, ref_id)
      values (new.user_id, new.book_id, 'book_finished', new.id);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists user_books_log_activity on public.user_books;
create trigger user_books_log_activity after insert or update of status on public.user_books
for each row execute procedure public.log_book_activity();

-- ---------------------------------------------------------------------
-- 10. Миний номын сангийн харагдац (тэмдэглэлийн тоо, захидал байгаа эсэхтэй)
--     security_invoker = RLS-ийг дуудаж буй хэрэглэгчээр шалгана.
-- ---------------------------------------------------------------------
create or replace view public.my_library with (security_invoker = true) as
select
  ub.id, ub.user_id, ub.book_id, ub.status, ub.started_at, ub.finished_at, ub.created_at,
  b.title, b.author, b.cover_url,
  (select count(*) from public.notes n
     where n.user_id = ub.user_id and n.book_id = ub.book_id)::int as note_count,
  exists (select 1 from public.author_letters l
     where l.user_id = ub.user_id and l.book_id = ub.book_id) as has_letter
from public.user_books ub
join public.books b on b.id = ub.book_id;

-- ---------------------------------------------------------------------
-- 11. Row Level Security
-- ---------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.note_kinds enable row level security;
alter table public.books enable row level security;
alter table public.user_books enable row level security;
alter table public.notes enable row level security;
alter table public.note_sheets enable row level security;
alter table public.note_images enable row level security;
alter table public.quotations enable row level security;
alter table public.comments enable row level security;
alter table public.comment_anchors enable row level security;
alter table public.friendships enable row level security;
alter table public.reactions enable row level security;
alter table public.book_circles enable row level security;
alter table public.circle_members enable row level security;
alter table public.author_letters enable row level security;
alter table public.reading_activity enable row level security;
alter table public.annual_reports enable row level security;
alter table public.notifications enable row level security;

-- profiles
create policy profiles_select on public.profiles for select to authenticated using (true);
create policy profiles_update_own on public.profiles for update to authenticated
  using (auth.uid() = id) with check (auth.uid() = id);

-- note_kinds, books: бүгд унших; бичих нь зөвхөн find_or_create_book() функцээр
create policy note_kinds_select on public.note_kinds for select to authenticated using (true);
create policy books_select on public.books for select to authenticated using (true);

-- user_books: зөвхөн өөрийнх
create policy user_books_select on public.user_books for select to authenticated using (auth.uid() = user_id);
create policy user_books_insert on public.user_books for insert to authenticated with check (auth.uid() = user_id);
create policy user_books_update on public.user_books for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy user_books_delete on public.user_books for delete to authenticated using (auth.uid() = user_id);

-- notes: хувийн / найзуудын / нийтийн
create policy notes_select on public.notes for select to authenticated
  using (public.can_view_note(user_id, visibility));
create policy notes_insert on public.notes for insert to authenticated
  with check (
    auth.uid() = user_id
    and (book_id is null or exists (
      select 1 from public.user_books ub where ub.user_id = auth.uid() and ub.book_id = notes.book_id))
  );
create policy notes_update on public.notes for update to authenticated
  using (auth.uid() = user_id)
  with check (
    auth.uid() = user_id
    and (book_id is null or exists (
      select 1 from public.user_books ub where ub.user_id = auth.uid() and ub.book_id = notes.book_id))
  );
create policy notes_delete on public.notes for delete to authenticated using (auth.uid() = user_id);

-- note_sheets: харагдах эрх нь пост-ыг дагана
create policy note_sheets_select on public.note_sheets for select to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id));
create policy note_sheets_insert on public.note_sheets for insert to authenticated
  with check (exists (select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid()));
create policy note_sheets_update on public.note_sheets for update to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid()))
  with check (exists (select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid()));
create policy note_sheets_delete on public.note_sheets for delete to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid()));

-- note_images
create policy note_images_select on public.note_images for select to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id));
create policy note_images_insert on public.note_images for insert to authenticated
  with check (
    auth.uid() = user_id
    and storage_path like (auth.uid()::text || '/%')
    and exists (select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid())
  );
create policy note_images_delete on public.note_images for delete to authenticated
  using (auth.uid() = user_id);

-- quotations
create policy quotations_select on public.quotations for select to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id));
create policy quotations_insert on public.quotations for insert to authenticated
  with check (auth.uid() = user_id and exists (
    select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid()));
create policy quotations_delete on public.quotations for delete to authenticated using (auth.uid() = user_id);

-- comments: зөвхөн өөрт харагдах пост дээр, хувийн биш бол
create policy comments_select on public.comments for select to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id));
create policy comments_insert on public.comments for insert to authenticated
  with check (
    auth.uid() = user_id and exists (
      select 1 from public.notes n
      where n.id = note_id and n.visibility <> 'private' and public.can_view_note(n.user_id, n.visibility))
  );
create policy comments_delete on public.comments for delete to authenticated
  using (auth.uid() = user_id or exists (
    select 1 from public.notes n where n.id = note_id and n.user_id = auth.uid()));

create policy comment_anchors_select on public.comment_anchors for select to authenticated
  using (exists (select 1 from public.comments c where c.id = comment_id));
create policy comment_anchors_insert on public.comment_anchors for insert to authenticated
  with check (exists (select 1 from public.comments c where c.id = comment_id and c.user_id = auth.uid()));

-- friendships
create policy friendships_select on public.friendships for select to authenticated
  using (auth.uid() in (requester_id, addressee_id));
create policy friendships_insert on public.friendships for insert to authenticated
  with check (auth.uid() = requester_id and status = 'pending');
create policy friendships_update on public.friendships for update to authenticated
  using (auth.uid() = addressee_id) with check (auth.uid() = addressee_id);
create policy friendships_delete on public.friendships for delete to authenticated
  using (auth.uid() in (requester_id, addressee_id));

-- reactions
create policy reactions_select on public.reactions for select to authenticated
  using (exists (select 1 from public.notes n where n.id = note_id));
create policy reactions_insert on public.reactions for insert to authenticated
  with check (
    auth.uid() = user_id and exists (
      select 1 from public.notes n
      where n.id = note_id and n.visibility <> 'private' and public.can_view_note(n.user_id, n.visibility))
  );
create policy reactions_delete on public.reactions for delete to authenticated using (auth.uid() = user_id);

-- book circles
create policy book_circles_select on public.book_circles for select to authenticated using (true);
create policy circle_members_select on public.circle_members for select to authenticated using (true);
create policy circle_members_insert on public.circle_members for insert to authenticated with check (auth.uid() = user_id);
create policy circle_members_delete on public.circle_members for delete to authenticated using (auth.uid() = user_id);

-- author letters: хувийн; нийтэд гаргасан бол бусад харна
create policy author_letters_select on public.author_letters for select to authenticated
  using (auth.uid() = user_id or visibility = 'public');
create policy author_letters_insert on public.author_letters for insert to authenticated with check (auth.uid() = user_id);
create policy author_letters_update on public.author_letters for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy author_letters_delete on public.author_letters for delete to authenticated using (auth.uid() = user_id);

-- reading_activity: зөвхөн өөрийнх (бичилтийг trigger хийнэ)
create policy reading_activity_select on public.reading_activity for select to authenticated using (auth.uid() = user_id);

-- annual_reports
create policy annual_reports_select on public.annual_reports for select to authenticated
  using (auth.uid() = user_id or visibility = 'public');
create policy annual_reports_insert on public.annual_reports for insert to authenticated with check (auth.uid() = user_id);
create policy annual_reports_update on public.annual_reports for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy annual_reports_delete on public.annual_reports for delete to authenticated using (auth.uid() = user_id);

-- notifications
create policy notifications_select on public.notifications for select to authenticated using (auth.uid() = user_id);
create policy notifications_update on public.notifications for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy notifications_delete on public.notifications for delete to authenticated using (auth.uid() = user_id);

grant select on public.my_library to authenticated;

-- ---------------------------------------------------------------------
-- 12. Файл хадгалалт (Storage)
--     avatars, covers — нийтэд харагдана. note-images — хувийн (signed URL).
--     Файл бүр өөрийн хэрэглэгчийн ID нэртэй хавтсанд хадгалагдана.
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('avatars',     'avatars',     true,  2097152, array['image/jpeg','image/png','image/webp']),
  ('covers',      'covers',      true,  2097152, array['image/jpeg','image/png','image/webp']),
  ('note-images', 'note-images', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists notera_avatars_read on storage.objects;
drop policy if exists notera_avatars_insert on storage.objects;
drop policy if exists notera_avatars_update on storage.objects;
drop policy if exists notera_avatars_delete on storage.objects;
drop policy if exists notera_covers_read on storage.objects;
drop policy if exists notera_covers_insert on storage.objects;
drop policy if exists notera_covers_delete on storage.objects;
drop policy if exists notera_noteimg_read on storage.objects;
drop policy if exists notera_noteimg_insert on storage.objects;
drop policy if exists notera_noteimg_delete on storage.objects;

create policy notera_avatars_read on storage.objects for select
  using (bucket_id = 'avatars');
create policy notera_avatars_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy notera_avatars_update on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy notera_avatars_delete on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

create policy notera_covers_read on storage.objects for select
  using (bucket_id = 'covers');
create policy notera_covers_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'covers' and (storage.foldername(name))[1] = auth.uid()::text);
create policy notera_covers_delete on storage.objects for delete to authenticated
  using (bucket_id = 'covers' and (storage.foldername(name))[1] = auth.uid()::text);

-- note-images: эзэмшигч өөрөө, эсвэл тухайн зураг хамаарах постыг харах эрхтэй хүн
create policy notera_noteimg_read on storage.objects for select to authenticated
  using (
    bucket_id = 'note-images' and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (select 1 from public.note_images ni where ni.storage_path = name)
    )
  );
create policy notera_noteimg_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'note-images' and (storage.foldername(name))[1] = auth.uid()::text);
create policy notera_noteimg_delete on storage.objects for delete to authenticated
  using (bucket_id = 'note-images' and (storage.foldername(name))[1] = auth.uid()::text);
