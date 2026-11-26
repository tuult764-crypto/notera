-- =====================================================================
-- ЗӨВХӨН хэрэв өмнө нь анхны (v1) schema.sql-ийг ажиллуулсан бол ажиллуул.
-- v1-ийн туршилтын тэмдэглэл, ном, найзын мэдээллийг УСТГАНА.
-- Хэрэглэгчийн бүртгэл (auth.users) болон profiles хүснэгт устахгүй.
-- Дараа нь schema.sql-ийг ажиллуулна.
-- =====================================================================
drop table if exists public.comments cascade;
drop table if exists public.note_reactions cascade;
drop table if exists public.author_letters cascade;
drop table if exists public.friendships cascade;
drop table if exists public.notes cascade;
drop table if exists public.user_books cascade;
