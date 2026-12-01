-- 联名日历 · Supabase 数据库结构
-- 使用方法：在 Supabase 项目的 SQL Editor 里粘贴并执行本文件，
-- 然后再执行 seed.sql 导入首批种子活动。
-- 本文件可重复执行（建表 / 策略均用 IF NOT EXISTS 保护）。

-- ============ events：共享日历上的活动（所有人共用同一张表） ============
create table if not exists public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null,                      -- 活动名，如「喜茶 × 合味道「喜茶面馆」」
  brand text not null,                      -- 品牌，如「喜茶」
  partner text,                             -- 联名对象，如「合味道」；纯优惠活动可为空
  type text not null default 'collab'
    check (type in ('collab', 'promo')),   -- collab=联名，promo=优惠活动
  category text not null default '奶茶',    -- 奶茶 / 咖啡 / 餐饮美食 / 购物 等（见 app.js CATEGORY_MAP）
  start_date date not null,                 -- 开始日期
  end_date date,                            -- 结束日期；为空表示售完即止 / 长期
  description text not null default '',     -- 活动简介
  price_note text,                          -- 价格信息，如「生打椰拉面 ¥22」
  source_url text,                          -- 来源链接（官方公告 / 新闻报道）
  order_name text,                          -- 点单入口名称，如「喜茶GO」
  order_hint text,                          -- 点单提示，如「微信搜索「喜茶GO」小程序」
  origin text not null default 'seed'
    check (origin in ('seed', 'user', 'manual', 'auto')),
                                            -- seed=官方种子，user=网友投稿，manual=手动补录，auto=自动 AI 搜集
  source_label text,                        -- 展示标记，如「网友投稿」
  created_at timestamptz not null default now()
);

create index if not exists events_start_date_idx on public.events (start_date);
create index if not exists events_end_date_idx on public.events (end_date);
create index if not exists events_type_idx on public.events (type);

-- ============ submissions：投稿链接记录（用于拦重复链接） ============
create table if not exists public.submissions (
  id uuid primary key default gen_random_uuid(),
  url text not null unique,                 -- 投稿链接，唯一：同一链接只能投一次
  status text not null default 'done'
    check (status in ('pending', 'done', 'failed')),
  event_id uuid references public.events (id) on delete set null,
  note text,
  created_at timestamptz not null default now()
);

create index if not exists submissions_url_idx on public.submissions (url);

-- ============ 行级安全策略（RLS） ============
-- 日历是公开共享的：任何人可读、任何人可投稿 / 补录。
-- 不开放 UPDATE / DELETE：改错、删错请到 Supabase 后台处理，
-- 避免有人恶意清空共享日历。
alter table public.events enable row level security;
alter table public.submissions enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'events' and policyname = 'events_select_all'
  ) then
    create policy "events_select_all" on public.events
      for select using (true);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'events' and policyname = 'events_insert_all'
  ) then
    create policy "events_insert_all" on public.events
      for insert with check (true);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'submissions' and policyname = 'submissions_select_all'
  ) then
    create policy "submissions_select_all" on public.submissions
      for select using (true);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'submissions' and policyname = 'submissions_insert_all'
  ) then
    create policy "submissions_insert_all" on public.submissions
      for insert with check (true);
  end if;
end $$;

-- ============ purchases：登录用户的购买记录（每人只能看到自己的） ============
-- 未登录游客的购买记录存在浏览器 localStorage；登录后读写这张表，换设备同步。
create table if not exists public.purchases (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
                                            -- 所属用户（Supabase Auth）
  event_id uuid references public.events (id) on delete set null,
                                            -- 关联的活动；手动记账时可为空
  title text not null,                      -- 买了什么，如「生打椰拉面」
  brand text,                               -- 品牌，如「喜茶」
  price numeric(10, 2) not null default 0,  -- 价格（元）
  date date not null,                       -- 购买日期
  note text,                                -- 备注
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists purchases_user_id_idx on public.purchases (user_id);
create index if not exists purchases_date_idx on public.purchases (date);

alter table public.purchases enable row level security;

-- 购买记录的 RLS：每个人只能读写自己的（select / insert / update / delete 全按 user_id 过滤）
do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'purchases' and policyname = 'purchases_select_own'
  ) then
    create policy "purchases_select_own" on public.purchases
      for select using (auth.uid() = user_id);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'purchases' and policyname = 'purchases_insert_own'
  ) then
    create policy "purchases_insert_own" on public.purchases
      for insert with check (auth.uid() = user_id);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'purchases' and policyname = 'purchases_update_own'
  ) then
    create policy "purchases_update_own" on public.purchases
      for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'purchases' and policyname = 'purchases_delete_own'
  ) then
    create policy "purchases_delete_own" on public.purchases
      for delete using (auth.uid() = user_id);
  end if;
end $$;

-- ============ checkins：活动打卡计数（匿名，按设备去重） ============
-- “我买到了”打卡：每台设备对每个活动只记一次；
-- 前端按 event_id 聚合计数，展示“X 人买到了”。
-- event_id 用 text 不做外键（演示活动的 demo-xx 也能打卡）。
create table if not exists public.checkins (
  id uuid primary key default gen_random_uuid(),
  event_id text not null,                  -- 活动 id
  device_id text not null,                 -- 浏览器生成的匿名设备 id（存在 localStorage，不含个人信息）
  created_at timestamptz not null default now(),
  unique (event_id, device_id)
);

create index if not exists checkins_event_id_idx on public.checkins (event_id);

alter table public.checkins enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'checkins' and policyname = 'checkins_select_all'
  ) then
    create policy "checkins_select_all" on public.checkins
      for select using (true);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'checkins' and policyname = 'checkins_insert_all'
  ) then
    create policy "checkins_insert_all" on public.checkins
      for insert with check (true);
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'checkins' and policyname = 'checkins_delete_all'
  ) then
    create policy "checkins_delete_all" on public.checkins
      for delete using (true);
  end if;
end $$;

-- ============ 迁移：给已建好的 events 表扩展 origin（加入 'auto'） ============
-- v1 建表时 origin 只允许 seed / user / manual；自动 AI 搜集写入的活动用 'auto'。
-- 全新执行本文件时建表已包含 'auto'，这段只是重复确认，不会报错。
do $$
begin
  alter table public.events drop constraint if exists events_origin_check;
  alter table public.events add constraint events_origin_check
    check (origin in ('seed', 'user', 'manual', 'auto'));
exception when others then
  raise notice 'origin 约束扩展跳过（已有约束命名可能不同，不影响使用）：%', sqlerrm;
end $$;
