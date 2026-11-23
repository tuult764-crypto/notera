# NOTERA — Full-stack starter

Монгол хэл дээрх уншлагын тэмдэглэл, номын сан, уншигчдын платформын эхний бүрэн-stack суурь.

## Технологи
- Next.js 15 App Router + TypeScript
- Supabase Auth
- PostgreSQL + Row Level Security (RLS)
- Supabase Storage (профайл зурагт дараагийн тохиргоо)

## 1. Шаардлага
- Node.js 20.9+
- Supabase account / project
- npm

## 2. Суулгах
```bash
npm install
cp .env.example .env.local
```
`.env.local` файлд Supabase төслийн URL болон anon key-гээ оруулна.

## 3. Өгөгдлийн сан
Supabase Dashboard → SQL Editor → New query хэсэгт `supabase/schema.sql` файлын агуулгыг бүхэлд нь хуулж ажиллуулна.

Supabase → Authentication → URL Configuration хэсэгт:
- Site URL: `http://localhost:3000`
- Redirect URLs: `http://localhost:3000/**`

Authentication → Providers хэсэгт Email provider идэвхтэй эсэхийг шалгана.

## 4. Ажиллуулах
```bash
npm run dev
```
Хөтөч дээр `http://localhost:3000` нээнэ.

## 5. Одоогийн боломж
- Нүүр хуудас
- И-мэйл + нууц үгээр бүртгүүлэх
- Нэвтрэх / гарах
- Шинэ хэрэглэгчид profile автоматаар үүсэх
- Хэрэглэгчийн хувийн номын сан
- Номын төлөв: reading / unread / noted / finished
- Номтой холбосон тэмдэглэл үүсгэх
- Тэмдэглэлийн цаасны өнгө сонгох
- Хувийн / найзууд / олон нийтэд харагдах тохиргоо
- PostgreSQL RLS хамгаалалт
- Book Circle, календарийн эхний UI загвар

## Дараагийн хөгжүүлэлтийн ажлууд
Энэ эхний сууринд дараах модулиудын backend/UI-г үргэлжлүүлэн нэмэх шаардлагатай:
1. Зураг upload + профайл засвар
2. Номын ISBN, cover зураг, давхардсан номын нэгдсэн каталог
3. Олон нийтийн feed, Book Circle-ийн бодит гишүүдийн тойрог
4. Найзын хүсэлт хүлээн авах / татгалзах UI
5. Эшлэл, тэмдэглэлийн зураг OCR болгон оруулах
6. Комментод сонгосон өгүүлбэрийн anchor
7. Эерэг reaction ба сэтгэгдлийн хүндэтгэлийн дүрэм, report/moderation
8. Зохиолчид бичих захидал, жилийн уншлагын тайлан
9. Монгол хэлний найруулга, зөв бичгийн туслах API (тусдаа үйлчилгээ/түлхүүр шаардлагатай)

## Аюулгүй байдлын санамж
- `service_role` түлхүүрийг browser/frontend-д хэзээ ч бүү байрлуул.
- `.env.local`-ийг GitHub-д бүү commit хий.
- Нууц үгийг NOTERA өөрөө хадгалахгүй; Supabase Auth удирдана.
- Нийтийн пост, комментын RLS бодлогыг production-д гаргахаас өмнө тестлэнэ.
