# JokerAI

**Görevleri listeleme. Yürüt.** Hedefini tek cümleyle yaz: JokerAI projeyi kurar, işi ekibe ve ajanlara dağıtır, analiz, taslak, içerik ve entegrasyon işlerini kendisi yürütür. Sen yalnızca kontrol eder ve onaylarsın.

| | |
|---|---|
| Canlı uygulama | https://jokerai.abdulsametok.com |
| Canlı API | https://api-jokerai.abdulsametok.com/api/health |
| Repo | https://github.com/Abdulsametok/jokerai-jai |
| Demo girişi | Giriş ekranındaki demo kullanıcı düğmeleri (parola: `jokerai2026`) |

Demo kullanıcıları: **Deniz Arslan** (Ar-Ge direktörü; projelerde yönetici ve ajan çıktılarını onaylayan kişi), **Mert Kaya** (kıdemli yapay zeka araştırmacısı), **Ece Yıldız** (deney ve test planlama mühendisi). Tüm veri sentetiktir; hayali bir Ar-Ge merkezi olan "NovaLab Ar-Ge" için üretilmiştir (6 kullanıcı, 3 proje, 20 görev).

**İçindekiler:** [Problem](#çözdüğü-problem) · [Mimari](#mimari) · [Kurulum](#sıfırdan-kurulum-ve-çalıştırma) · [Ortam değişkenleri](#ortam-değişkenleri) · [Testler](#testler-ve-beklenen-sonuçlar) · [Bilinen eksikler](#bilinen-eksikler) · [İş akışları](#klonlanan-iş-akışları) · [AI katmanı](#ai-native-katman-execution-first) · [Güvenlik](#güvenlik) · [Metrikler](#metrik-tablosu)

## Çözdüğü problem

Klasik iş yönetimi araçları işi **listeler**, yürütmeyi insana bırakır. Bir yönetici hedefi elle görevlere böler, sorumluları tek tek seçer, ilk taslakları birine yazdırır ve iş bitince sıradaki kişinin bunu fark etmesini bekler. Aracın kendisi hiçbir işi ilerletmez.

JokerAI aynı proje/görev yönetimi akışını sunar ve üstüne yürütmeyi ekler: ajan hedefi plana çevirir, kendi yapabileceği görevleri (analiz, taslak, içerik, entegrasyon spesifikasyonu, kontrol listesi) bitmiş çıktı olarak teslim eder, insan yalnızca onaylar ya da geri bildirimle reddeder. Onaylanan her iş sıradaki adımı kendiliğinden başlatır.

| | |
|---|---|
| Seçilen Fortune 500 firması | **FedEx** |
| Firmanın kullandığı SaaS | **Asana** (iş ve proje yönetimi) |
| Kullanım kanıtı | [asana.com/case-study/fedex](https://asana.com/case-study/fedex) |

**Klonlanan ana değer akışı:** ekipler arası işi tek bir yerde planlamak, sahiplik ve son tarihlerle takip etmek, ilerlemeyi görünür kılmak ve iş birliğini görev bağlamında yürütmek. JokerAI bu akışın işlevini kendi markası, kendi arayüzü ve kendi koduyla yeniden kurar. Rakip ürünün adı, logosu, renkleri ve giriş ekranı kullanılmaz, hiçbir içerik scrape edilmez.

## Mimari

```mermaid
flowchart LR
  B[Tarayıcı<br/>Next.js 16 / Vercel] -- "JSON + HttpOnly cookie" --> A[Rails 8.1 API<br/>Puma / Render]
  A --> P[(PostgreSQL)]
  A -- "Solid Queue" --> J[Arka plan işleri<br/>plan / yürütme / sonraki adım / webhook]
  J --> P
  J --> R{Hibrit yönlendirici}
  R -- "0 token" --> T[Şablon motoru]
  R -- "push" --> L[LLM sağlayıcıları<br/>OpenAI, Gemini, Anthropic, HF...]
  R -- "pull kuyruğu" --> W[Harici ajan worker'ı<br/>scripts/agent_worker.js]
  R -- "ajan yok" --> H[İnsana devir]
  A <--> G[GitHub<br/>OAuth, repo, Actions]
```

| Katman | Teknoloji | Konum |
|--------|-----------|-------|
| Frontend | Next.js 16 (App Router, Cache Components), React 19, Tailwind 4, SWR, dnd-kit, Better Auth (yalnızca GitHub OAuth) | [web/](web/) |
| API | Rails 8.1 `--api`, Puma, bcrypt, rack-cors | [api/](api/) |
| Veritabanı | PostgreSQL 17 (uygulama ve Solid Queue tabloları aynı veritabanında) | [api/db/schema.rb](api/db/schema.rb) |
| Arka plan işleri | Solid Queue; production'da Puma içinde eklenti olarak çalışır (`SOLID_QUEUE_IN_PUMA=1`), ayrı worker gerekmez | [api/app/jobs/](api/app/jobs/) |
| AI katmanı | Girdi kalkanı, hibrit yönlendirici, ajan kayıt defteri, LLM istemcileri | [api/app/services/](api/app/services/) |
| Harici ajan köprüsü | Bağımlılıksız Node betiği; Bearer token ile görev çeker | [scripts/agent_worker.js](scripts/agent_worker.js) |
| Deploy | Render Blueprint (API + Postgres), Vercel (frontend), Cloudflare DNS | [render.yaml](render.yaml), [docs/DEPLOY.md](docs/DEPLOY.md) |

Bir hedefin yolu: `POST /api/goals` → `PlanGoalJob` (plan) → kullanıcı planı onaylar → `GoalProjectBuilder` projeyi ve görevleri kurar → bağımlılığı karşılanmış her ajan görevi için `ExecuteTaskJob` → çıktı (`artifact`) "İncelemede"ye düşer → onay → `NextStepJob` sıradaki görevi başlatır ya da sorumluya brif yazar. Her LLM çağrısı token, maliyet ve süreyle `agent_runs` tablosuna yazılır.

## Sıfırdan kurulum ve çalıştırma

**Gereksinimler:** Ruby 3.3 ([api/.ruby-version](api/.ruby-version): 3.3.12), Node 20.9+, Docker (PostgreSQL için). Hiçbir API anahtarı zorunlu değildir.

> **Windows (PowerShell):** `bin/rails ...` yerine `ruby bin/rails ...` yazın.

```bash
# 1) Repo
git clone https://github.com/Abdulsametok/jokerai-jai.git
cd jokerai-jai

# 2) PostgreSQL 17 (5433 portunda; kullanıcı/parola: jokerai)
docker run -d --name jokerai-pg -p 5433:5432 \
  -e POSTGRES_USER=jokerai -e POSTGRES_PASSWORD=jokerai \
  -v jokerai-pg-data:/var/lib/postgresql/data postgres:17-alpine

# 3) API  ->  http://localhost:3001
cd api
bundle install
bin/rails db:prepare        # development + test veritabanları, şema, sentetik demo verisi
bin/rails server -p 3001

# 4) Frontend (ikinci terminal)  ->  http://localhost:3000
cd web
npm install
npm run dev
```

`db:prepare` sonunda şu satır görünmelidir:

```
Demo verisi hazır: {:users=>6, :projects=>3, :tasks=>20} | Varsayılan ajan: Gemini 3.5 Flash-Lite (Sistem) (pending_test)
```

Ardından http://localhost:3000 adresini açıp demo kullanıcı düğmelerinden biriyle girin. Hızlı kontrol:

```bash
curl http://localhost:3001/api/health
# {"status":"ok","app":"jokerai-api",...,"database":"ok","jobs":{"adapter":"async"}}
```

Demo verisini sıfırlamak için: `bin/rails demo:reset` (api klasöründe).

### Anahtarsız kurulumda ne çalışır?

| Özellik | Anahtarsız (varsayılan) | Gerekli olan |
|---------|------------------------|--------------|
| Proje, görev, pano, yorum, bildirim, Görevlerim, analitik | Çalışır | - |
| Hedef → plan | Çalışır (deterministik çevrimdışı istemci) | Gerçek plan için `OPENAI_API_KEY` |
| Şablonla karşılanan rutin görevler (0 token) | Çalışır | - |
| Üretken ajan görevleri | Görev **"insan gerekli"** durumuna düşer: seed ile gelen varsayılan ajan anahtarı olmadığı için `pending_test` durumundadır ve aktif ajan yoktur | İlk `db:prepare` öncesinde `GEMINI_API_KEY` tanımlamak **ya da** Ajanlarım ekranından bir ajan ekleyip testini geçirmek |
| GitHub ile giriş, repo bağlama | Kapalı (parola ile giriş çalışır) | `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET` |
| Harici ajan (yerel Claude Code vb.) | Kapalı | Ajanlarım ekranından token üretip [scripts/agent_worker.js](scripts/agent_worker.js) çalıştırmak |

## Ortam değişkenleri

Tüm değişkenler açıklamalarıyla [.env.example](.env.example) dosyasındadır. Yerelde hiçbiri zorunlu değildir.

```bash
cp .env.example web/.env.local   # Next.js kendiliğinden okur
cp .env.example .env             # API için; aşağıdaki gibi kabuğa yüklenir
```

Rails `.env` dosyasını kendiliğinden okumaz (dotenv yok). API'yi başlatmadan önce aynı terminalde yükleyin:

```bash
set -a; source .env; set +a                                   # bash / zsh / Git Bash
```

```powershell
Get-Content .env | Where-Object { $_ -match '^\s*[^#\s][^=]*=.' } | ForEach-Object { $k, $v = $_ -split '=', 2; Set-Item "Env:$($k.Trim())" $v }
```

| Değişken | Nerede | Zorunlu mu? | Açıklama |
|----------|--------|-------------|----------|
| `DB_HOST`, `DB_PORT`, `DB_USERNAME`, `DB_PASSWORD` | API | Hayır | Development/test veritabanı. Varsayılan: `localhost`, `5433`, `jokerai`, `jokerai` |
| `DATABASE_URL` | API | Production'da evet | Tek bağlantı adresi (Render kendisi verir) |
| `SECRET_KEY_BASE` | API | Production'da evet | Oturum ve şifreleme anahtarlarının kaynağı |
| `ADMIN_TOKEN` | API | Production'da evet | Demo reset ve iş kuyruğu doğrulama uç noktalarını korur |
| `CORS_ORIGINS` | API | Production'da evet | İzinli frontend adresleri (CORS ve Origin kontrolü) |
| `ALLOWED_HOSTS` | API | Production'da evet | İzinli Host başlıkları |
| `OPENAI_API_KEY`, `OPENAI_MODEL` | API | Production'da evet | Planlama ve derin üretim. Development/test'te yoksa çevrimdışı istemci kullanılır |
| `GEMINI_API_KEY` | API | Hayır | Seed ile oluşan varsayılan sistem ajanını aktif eder |
| `HF_API_TOKEN`, `HF_MODEL`, `HF_API_ENDPOINT` | API | Hayır | Hafif üretim katmanı (Hugging Face) |
| `SLACK_WEBHOOK_URL`, `WEBHOOK_URL`, `FRONTEND_URL` | API | Hayır | Proje webhook'u yokken kullanılan genel bildirim adresi |
| `PUBLIC_API_URL`, `APP_URL` | API | Hayır | GitHub Actions geri çağrı adresi; OpenRouter başlığı |
| `SOLID_QUEUE_IN_PUMA`, `JOB_THREADS`, `JOB_CONCURRENCY`, `RAILS_MAX_THREADS`, `WEB_CONCURRENCY`, `PORT` | API | Hayır | Süreç ayarları ([render.yaml](render.yaml) içindeki değerler) |
| `NEXT_PUBLIC_API_URL` | Web | Hayır | API adresi. Varsayılan: `http://localhost:3001` |
| `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET` | Web | Hayır | GitHub OAuth uygulaması. Callback: `<frontend>/api/auth/callback/github` |
| `BETTER_AUTH_SECRET`, `BETTER_AUTH_URL` | Web | GitHub girişi açıksa evet | OAuth çerez şifreleme anahtarı ve frontend'in dış adresi |
| `JOKERAI_API_URL`, `JOKERAI_AGENT_TOKEN`, `JOKERAI_AGENT_RUNNER` ... | Worker | Yalnızca harici ajan için | [scripts/agent_worker.js](scripts/agent_worker.js) başındaki açıklamaya bakın |

## Testler ve beklenen sonuçlar

Aşağıdaki sonuçlar 2026-12-29 tarihinde temiz bir veritabanında (Ruby 3.3.12, Node 24, PostgreSQL 17) alınmıştır. Testler API anahtarı ve internet gerektirmez; LLM çağrıları çevrimdışı ve sahte istemcilerle yapılır.

### 1. API testleri

```bash
cd api
bin/rails test
```

Beklenen son satır (yaklaşık 10-20 saniye):

```
66 runs, 586 assertions, 0 failures, 0 errors, 0 skips
```

| Dosya | Test | Kapsam |
|-------|------|--------|
| [agent_pipeline_test.rb](api/test/integration/agent_pipeline_test.rb) | 10 | Hedef → plan → kabul → otomatik yürütme → onay → sonraki adım, geri bildirimle ret → yeni sürüm, LLM kesintisi |
| [authentication_test.rb](api/test/integration/authentication_test.rb) | 7 | Giriş, kayıt, cookie bayrakları, Origin kontrolü |
| [authorization_test.rb](api/test/integration/authorization_test.rb) | 7 | Üyelik bazlı yetki (404/403) |
| [productivity_modules_test.rb](api/test/integration/productivity_modules_test.rb) | 4 | Canlı pano olayları, Slack webhook'u, görev kırılımı, analitik |
| [agents_registry_test.rb](api/test/integration/agents_registry_test.rb), [ai_eval_test.rb](api/test/integration/ai_eval_test.rb), [health_test.rb](api/test/integration/health_test.rb) | 3 + 3 + 3 | Ajan kayıt defteri (anahtar maskeleme), eval uç noktaları, sağlık kontrolü |
| [external_agent_bridge_test.rb](api/test/integration/external_agent_bridge_test.rb), [github_integration_test.rb](api/test/integration/github_integration_test.rb), [seed_test.rb](api/test/integration/seed_test.rb) | 2 + 1 + 1 | Harici ajan kuyruğu, GitHub bağlantısı, idempotent seed |
| [api/test/services/](api/test/services/) | 25 | Girdi kalkanı, hibrit yönlendirici, ajan seçimi ve yedeğe düşme, eval kapıları, GitHub ve Anthropic istemcileri |

> Test veritabanını **seed'lemeyin** (`RAILS_ENV=test bin/rails db:prepare` ya da `db:seed` çalıştırmayın). Seed kalıcı bir ajan kaydı bıraktığı için 10 test başarısız olur. Düzeltmek için: `RAILS_ENV=test bin/rails db:drop db:create db:schema:load`.

### 2. Frontend kontrolleri

```bash
cd web
npx eslint .          # beklenen: çıktı yok, çıkış kodu 0
npx tsc --noEmit      # beklenen: çıktı yok, çıkış kodu 0
npm run build         # beklenen: 14 sayfalık rota tablosu, çıkış kodu 0
```

Build sırasında `Social provider github is missing clientId or clientSecret` uyarısı GitHub anahtarları tanımlı değilken normaldir. Frontend için otomatik birim/uçtan uca test yoktur ([Bilinen eksikler](#bilinen-eksikler)).

### 3. AI değerlendirme seti (60 senaryo)

```bash
ruby api/eval/run_eval.rb     # repo kökünden; veritabanı gerektirmez
```

Beklenen çıktı:

```
=== JokerAI Eval Benchmark (60 scenarios) ===
Rules-only      Top-1: 80.0% (48/60) | Security: 100.0% | FP: 0 | p95: ~0.5ms
Hybrid-pipeline Top-1: 98.33% (59/60) | Security: 100.0% | FP: 0 | p95: ~0.5ms
0-Token LLM Bypass Rate: 41.67% (25/60)

Hybrid failures (1):
  - [edge-04] Subtle missing-data request without explicit keywords: expected=human_handoff got=light_generative
```

Komut [docs/EVAL_REPORT.md](docs/EVAL_REPORT.md) ve [api/eval/latest_report.json](api/eval/latest_report.json) dosyalarını yeniden yazar (zaman damgası ve gecikme değerleri değişir).

### 4. Elle duman testi

```bash
curl http://localhost:3001/api/health
# beklenen: "status":"ok" ve "database":"ok"

curl -i -X POST http://localhost:3001/api/session \
  -H "Origin: http://localhost:3000" -H "Content-Type: application/json" \
  -d '{"email":"deniz@novalab.test","password":"jokerai2026"}'
# beklenen: HTTP/1.1 201 Created ve  set-cookie: jokerai_session=...; httponly; samesite=lax
```

Canlı ortam için doğrulama komutları [docs/DEPLOY.md](docs/DEPLOY.md) dosyasındadır. Canlı `/api/health` yanıtında `jobs.alive_processes` altında `Worker`, `Dispatcher` ve `Scheduler` görünmelidir.

## Bilinen eksikler

**Kurulum ve test**

- Rails `.env` dosyasını kendiliğinden okumaz; değişkenler kabuğa elle yüklenir ([Ortam değişkenleri](#ortam-değişkenleri)).
- Anahtarsız yerel kurulumda üretken ajan görevleri yürütülmez, "insan gerekli" durumuna düşer. Uçtan uca ajan akışını yerelde görmek için bir LLM anahtarı gerekir.
- Test yalıtımı eksik: test veritabanı seed'lenirse 10 test başarısız olur (yukarıdaki not).
- `bin/rails eval:run`, seed'lenmiş ve aktif ajanı olmayan bir veritabanında **%61,67** verir, çünkü üretken senaryoların tamamı insana devredilir. Belgelenen %98,33 sonucu `ruby api/eval/run_eval.rb` ile ve test ortamında yeniden üretilir.
- Frontend için otomatik test yoktur (yalnızca ESLint, TypeScript ve build). Uçtan uca tarayıcı testi ve CI hattı (GitHub Actions) yoktur.
- GitHub entegrasyonu, harici ajan köprüsü ve Gemini/Anthropic gibi sağlayıcılar otomatik testlerde sahte istemcilerle doğrulanır; gerçek servislerle otomatik test yoktur.

**Güvenlik ve bağımlılıklar**

- `next@16.4.2` için `npm audit` orta seviyede açıklar bildirir (önbellek ve bilgi sızıntısı duyuruları; düzeltme 16.5.3 sürümünde). İlk `npm run build` denemesi bu uyarıyla durabilir, ikinci deneme tamamlanır. Sürüm yükseltmesi henüz yapılmadı.
- `BETTER_AUTH_SECRET` tanımlı değilse koddaki herkese açık yedek değer kullanılır ([web/lib/auth.ts](web/lib/auth.ts)). Production'da mutlaka tanımlanmalıdır.
- GitHub girişi `repo` ve `workflow` kapsamlarını ister; bu, yalnızca giriş için gerekenden geniş bir yetkidir (repo oluşturma ve Actions iş akışı kurma özellikleri için alınır).
- Giriş, frontend ve API aynı sitenin alt alan adlarında olduğunda çalışır; `*.vercel.app` önizleme adreslerinde oturum çerezi gönderilmez.

**Ürün ve altyapı**

- Eval setindeki bir sınır durumu (`edge-04`: anahtar kelime içermeyen eksik veri isteği) yanlış sınıflandırılır.
- Development'ta iş kuyruğu bellek içidir (`async`); sunucu yeniden başlarsa bekleyen işler kaybolur. Production'da Solid Queue kalıcıdır.
- Render ücretsiz katmanı 15 dakika boşta kalınca uyur (ilk istek yavaş gelir) ve ücretsiz veritabanı 30 gün sonra silinir; kurtarma adımları [docs/DEPLOY.md](docs/DEPLOY.md) dosyasındadır.
- [render.yaml](render.yaml) yalnızca OpenAI değişkenlerini tanımlar; `GEMINI_API_KEY`, `HF_API_TOKEN`, GitHub OAuth ve Better Auth değişkenleri Render ve Vercel panellerinden elle eklenir.
- Tüm demo verisi sentetiktir; gerçek müşteri verisi ya da gerçek entegrasyon verisi yoktur.
- [Metrik tablosundaki](#metrik-tablosu) süre, token ve maliyet değerleri ilk sürüme (2026-10-18) aittir; sonradan eklenen özelliklerin geliştirme maliyeti tabloya işlenmemiştir. Satır sayısı günceldir.
- [api/README.md](api/README.md) ve [web/README.md](web/README.md) çerçevelerin varsayılan dosyalarıdır; geçerli belge bu dosyadır.

## Klonlanan iş akışları

| # | İş akışı | Kapsam |
|---|----------|--------|
| 1 | Proje ve görev yönetimi (liste) | Proje oluşturma, bölümler, görev ekleme/düzenleme/silme, sorumlu, son tarih, öncelik, efor, alt görev, bağımlılık, tamamlama, ilerleme |
| 2 | Kanban pano | Sürükle-bırak ile bölüm ve sıra değiştirme, kalıcı sıralama, "Tamamlandı" sütununda otomatik tamamlama |
| 3 | İş birliği | Yorum, `@bahsetme`, aktivite akışı, Görevlerim ekranı, gelen kutusu bildirimleri |
| 4 | Hedeften projeye (AI) | Hedef → plan → otomatik yürütme → insan onayı → sonraki adım |

**1. Liste görünümü.** Proje oluştur, bölümlere (Yapılacak, Devam ediyor, İncelemede, Tamamlandı) görev ekle. Görevlere sorumlu, son tarih, öncelik, alt görev ve bağımlılık ver; satır içinden tamamla veya çekmecede düzenle. Proje ilerlemesi otomatik hesaplanır.

**2. Kanban pano.** Aynı proje pano görünümünde açılır. Kartları sürükleyip bırakarak bölüm ve sıra değiştirilir; sıra sunucuda kalıcıdır. "Tamamlandı" sütununa taşımak görevi tamamlar, oradan çıkarmak yeniden açar.

**3. İş birliği.** Görev çekmecesinde yorum yazılır; `@` ile ekip arkadaşı seçilir ve bahsedilen kişiye bildirim gider. Her değişiklik aktivite akışına düşer. **Görevlerim** ekranı kişiye atanan işleri Gecikmiş, Bugün, Bu hafta, Daha sonra şeklinde gruplar. Gelen kutusu atama, bahsetme, yorum, tamamlama ve onay isteklerini toplar.

### Ek modüller

| Modül | Ne yapar |
|-------|----------|
| Ajanlarım | Ajan kayıt defteri: iç LLM ajanları (OpenAI, Gemini, Anthropic, Groq, OpenRouter, Hugging Face, özel API) ve harici worker'lar. API anahtarları şifreli saklanır ve arayüze maskeli döner; her ajan bağlantı testinden geçmeden aktif olmaz |
| Harici ajan köprüsü | Yerel bir kodlama ajanı (ör. Claude Code CLI) [scripts/agent_worker.js](scripts/agent_worker.js) ile Bearer token kullanarak görev çeker, sonucu geri yazar |
| Görev kırılımı | Dağınık toplantı notunu ya da müşteri isteğini bağımlılık sıralı, efor tahminli görev kartlarına çevirir |
| GitHub | GitHub ile giriş, projeye repo bağlama ya da yeni repo açma, görevi GitHub Actions'a gönderme |
| Webhook'lar | Proje olaylarını Slack'e ya da genel bir adrese iletir |
| Ekip & Analitik | Ekip iş yükü dengesi ve ajanların kazandırdığı tahmini süre/maliyet |
| AI maliyeti | Toplam maliyet, onaylanan çıktı başına maliyet, iş türüne göre maliyet, eval raporu |

## AI-native katman: execution-first

1. **Hedef → plan.** Kullanıcı bir hedef yazar. Ajan hedefi 5-8 teslim edilebilir göreve böler, bağımlılık sırasını kurar, ekip üyelerinin yeteneklerine ve açık iş yüküne göre sorumlu önerir, kendi yürütebileceği görevleri işaretler ve riskleri listeler.
2. **İnsan planı düzenler.** Plan önizlemesinde görev çıkarılır, sorumlu değiştirilir ya da ek bağlamla yeniden planlatılır. "Onayla" ile proje, görevler, alt görevler ve bağımlılıklar oluşturulur.
3. **Ajan hemen yürütür.** Bağımlılığı karşılanmış ajan görevleri arka planda çalışır. Ajan bitmiş bir iş teslim eder, görevi "İncelemede"ye taşır ve proje yöneticilerine onay isteği gönderir.
4. **Onay veya geri bildirimle ret.** Yönetici çıktıyı okur. Onaylarsa görev tamamlanır. Reddederse yazdığı geri bildirimle ajan yeni bir sürüm üretir; sürüm geçmişi saklanır.
5. **Sonraki adım.** Bir görev tamamlandığında ona bağlı sonraki adım hazır hale gelir. Sonraki görev ajan göreviyse ajan onu kendiliğinden başlatır ve önceki onaylı çıktıları bağlam olarak kullanır. İnsan göreviyse ajan sorumluya başlangıç brifi yazar ve bildirim gönderir.
6. **Maliyet paneli.** Her LLM çağrısı token, maliyet ve süre ile `agent_runs` tablosuna yazılır.

### Kullanıcıya hangi adımı kazandırıyor?

| Adım | Klasik iş yönetimi aracında | JokerAI'da |
|------|-----------------------------|------------|
| Planlama | Yönetici hedefi elle görevlere böler, sırayı ve sorumluları belirler | Ajan planı önerir; yönetici yalnızca düzenleyip onaylar |
| Atama | Kimin müsait ve yetkin olduğu tek tek düşünülür | Yetenek ve açık iş yüküne göre öneri gelir |
| İlk taslak | Analiz, duyuru metni, uygulama planı, kontrol listesi bir çalışana yazdırılır | Ajan bitmiş taslağı teslim eder; insan okur ve onaylar ya da düzeltme ister |
| Devir | Önceki iş bitince sıradaki kişi kendisi fark edip bağlamı toplar | Ajan sıradaki görevi kendiliğinden başlatır ya da sorumluya brif ve bildirim gönderir |

Kazanılan adım: **görevi yazma, ilk taslağı üretme ve devri takip etme** işleri insandan çıkar. İlk sürümün canlı ölçümünde 7 görevli bir proje, plan dahil 94 saniyede yürütülüp onaya sunuldu ([Metrik tablosu](#metrik-tablosu)).

### AI teknik ayrıntıları

- LLM çağrıları ve API anahtarları yalnızca Rails'tedir; tarayıcıya anahtar gitmez.
- **Güvenlik kalkanı ([Security::InputGuard](api/app/services/security/input_guard.rb)):** Tüm LLM kapılarında ilk adım olarak çalışır; doğrudan/dolaylı prompt injection, ortam değişkeni sızdırma, bölünmüş karakter gizleme ve XML/JSON sınır ihlallerini 0 token ile engeller. Görev verisi `<untrusted_task_context>` içine izole edilir.
- **Hibrit yönlendirici ([HybridExecutionRouter](api/app/services/hybrid_execution_router.rb)):** Her görev için sırayla şu yolları dener:
  1. `repeatable` (0 token): rutin şablonlar ya da aynı projede onaylanmış benzer çıktılar yeniden kullanılır.
  2. `external_worker`: göreve atanmış harici ajan çevrimiçiyse (son 2 dakikada heartbeat) görev onun kuyruğuna alınır.
  3. `internal_llm`: aktif iç ajanlar uzmanlık ve maliyet katmanına göre seçilir. Düşük karmaşıklıklı işler ücretsiz/ucuz ajana, çoklu bağımlılık ve reddedilmiş revizyonlar güçlü ajana gider. Birincil ajan hata verirse sıradaki aktif ajan devreye girer.
  4. `human_handoff`: uygun ya da çevrimiçi ajan yoksa görev dürüstçe insana devredilir.
  5. Kayıt defteri boşsa klasik `light_generative` (Hugging Face) / `deep_generative` (OpenAI Structured Outputs) yönlendirmesi kullanılır.
- **Dürüst insan devri:** Eksik veri ya da yetki sınırı aşımında (`can_execute: false`) ajan sahte çıktı üretmez; görevi `needs_human` durumuna alıp eksikleri açıkça yazar.
- **60 senaryoluk eval seti ([docs/EVAL_REPORT.md](docs/EVAL_REPORT.md)):** Kural modunda Top-1 **%80,0**, tam hibrit hatta **%98,33** (59/60), prompt injection yakalamada **%100** (0 yanlış pozitif), 0 token ile karşılanan oran **%41,67**.
- Development ve testte anahtar yoksa deterministik çevrimdışı istemci kullanılır. Production'da anahtar yoksa çağrı hata verir; sahte çıktı üretilmez.
- LLM kesintisinde ajan görevi "başarısız" durumuna geçer ve tekrar çalıştırılabilir.

### Demo akışı (yaklaşık 4 dakika)

1. Deniz olarak gir. Görevlerim ekranında gecikmiş ve bugünkü işler görünür. Bir projeyi aç, liste ve pano arasında geç, bir kartı "Devam ediyor" sütununa sürükle.
2. Bir görevde yorum yaz, `@` yazıp listeden Mert Kaya'yı seç. Mert'e geçince gelen kutusunda bildirim görünür.
3. Deniz'e dön, "Hedef ver, ajan yürütsün" ekranında örnek bir hedef seç ve "Planı çıkar"a bas. Plan önizlemesinde bir görevin sorumlusunu değiştir ve onayla.
4. Projede ilk ajan görevi "İncelemede"ye gelir. Çıktıyı geri bildirimle reddet; v2 gelir. Onayla; görev tamamlanır ve sıradaki ajan görevi kendiliğinden başlar.
5. "Ajanlarım" ekranında kayıtlı ajanları, "AI maliyeti" ekranında toplam maliyeti ve onaylanan çıktı başına maliyeti göster.

## Güvenlik

- Parolalar bcrypt (`has_secure_password`) ile hash'lenir.
- Oturum belirteci tarayıcıda JavaScript'in erişebileceği bir yerde saklanmaz. `HttpOnly; Secure; SameSite=Lax` cookie kullanılır (`Secure` bayrağı production'da eklenir), veritabanında yalnızca SHA-256 özeti tutulur ve oturum 7 gün geçerlidir.
- Yetkilendirme her istekte üyelik üzerinden yapılır. Üyesi olunmayan proje ve görevler 404 döner. Ajan çıktısını onaylama/reddetme ve üye yönetimi yalnızca proje sahibi ve yöneticilere açıktır (403). Hedefler sahibine özeldir.
- CSRF'e karşı, GET dışındaki isteklerde `Origin` başlığı izin listesiyle karşılaştırılır. CORS yalnızca frontend alan adına açıktır.
- Ajan API anahtarları Active Record Encryption ile şifreli saklanır. Harici ajan token'ı yalnızca oluşturulurken bir kez gösterilir; veritabanında özeti tutulur.
- Giriş ve kayıt uç noktalarında hız sınırı vardır. Demo reset uç noktası `X-Admin-Token` ile korunur.

## Deploy ve veri kurtarma

Render (API + Postgres, [render.yaml](render.yaml) Blueprint), Vercel (frontend), Cloudflare DNS. Adımlar, canlı doğrulama komutları, demo reset, `pg_dump`/`pg_restore` ve doğrulanmış kurtarma tablosu [docs/DEPLOY.md](docs/DEPLOY.md) dosyasındadır.

## Metrik tablosu

Ayrıntılı oturum kaydı: [docs/METRICS.md](docs/METRICS.md). Süre, token ve maliyet satırları ilk sürüme (2026-10-18) aittir; satır sayısı 2026-12-29 itibarıyla günceldir.

| Metrik                                       | Değer                                                                                                 |
| -------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| Toplam token maliyeti, geliştirme süreci ($) | **~$39,45** (Grok API liste değeri; Cursor aboneliği kapsamında kullanıldı), ilk sürüm                |
| Toplam token, geliştirme süreci              | 35.813.015 token (35,56M girdi / 249K çıktı), ilk sürüm                                               |
| Toplam token maliyeti, canlı ürün içi AI ($) | **$0,004955** (2026-10-18 itibarıyla canlıdaki tüm ajan çağrıları, 12 çağrı)                          |
| Toplam çalışma süresi (saat)                 | 2,9 saat (ilk sürüm)                                                                                  |
| Satır sayısı (LOC)                           | 18.026 (boş satırsız; API uygulama 6.836, API config 446, migration+seed 927, API test 1.858, rake+eval 54, web 7.415, worker betiği 490) |
| Kullanılan model(ler)                        | Geliştirme: Cursor Auto (Grok). Ürün içi ajan: OpenAI gpt-4o-mini (varsayılan), kayıt defterinden eklenen diğer sağlayıcılar |
| Coding agent(lar)                            | Cursor Agent                                                                                          |
| Agent oturum sayısı                          | 2 (ilk sürüm)                                                                                         |

### Örnek canlı işleyiş maliyeti

Canlı ortamda bir hedef baştan sona yürütüldü ve maliyet `agent_runs` kaydından, işlem öncesi ve sonrası farkıyla ölçüldü (2026-10-18).

Hedef: *"Kurumsal müşterilere yeni iade sürecini duyuran bir lansman hazırla"*

| Adım | LLM çağrısı | Açıklama |
|------|-------------|----------|
| Hedef planlama | 1 | 7 görevlik plan, sorumlu önerileri ve riskler (14 sn) |
| Görev yürütme | 4 | Ajan görevlerinin bitmiş çıktıları |
| Revizyon | 1 | Geri bildirimle reddedilen çıktının v2'si |
| Sonraki adım brifi | 3 | İnsan görevlerine başlangıç notu |
| **Toplam** | **9** | **8.166 girdi / 4.516 çıktı token, $0,003935, 94 saniye, 7/7 görev tamamlandı** |

Yani bir hedefin plandan teslime kadar yürütülmesi yaklaşık **0,4 sent** tutuyor. Aynı fiyatla 1 dolara yaklaşık 250 hedef yürütülebilir.
