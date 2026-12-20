# Fully synthetic demo data for the fictional "NovaLab Ar-Ge" R&D center.
# run! is idempotent (find_or_create_by!), reset! wipes app tables first.
class DemoSeed
  PASSWORD = "jokerai2026".freeze
  APP_TABLES = %w[
    webhook_deliveries project_webhooks
    notifications activities comments artifacts agent_runs goals tasks sections
    project_memberships projects agents sessions users teams job_checks
  ].freeze

  TEAMS = [ "Ar-Ge Yönetimi", "Yapay Zeka & Veri", "Sistem & Donanım", "Ürün & Patent" ].freeze

  USERS = [
    { key: :deniz, name: "Deniz Arslan", email: "deniz@novalab.test", title: "Ar-Ge Direktörü", team: "Ar-Ge Yönetimi", skills: %w[yönetim bütçe onay patent] },
    { key: :ece, name: "Ece Yıldız", email: "ece@novalab.test", title: "Deney & Test Planlama Mühendisi", team: "Sistem & Donanım", skills: %w[deney test validasyon planlama] },
    { key: :mert, name: "Mert Kaya", email: "mert@novalab.test", title: "Kıdemli Yapay Zeka Araştırmacısı", team: "Yapay Zeka & Veri", skills: %w[analiz model benchmark raporlama] },
    { key: :selin, name: "Selin Demir", email: "selin@novalab.test", title: "Teknik Dokümantasyon & Hibe Uzmanı", team: "Ürün & Patent", skills: %w[içerik yayın hibe dokümantasyon] },
    { key: :burak, name: "Burak Şahin", email: "burak@novalab.test", title: "Gömülü Sistem & API Mimarı", team: "Sistem & Donanım", skills: %w[api entegrasyon gömülü telemetri] },
    { key: :zeynep, name: "Zeynep Aydın", email: "zeynep@novalab.test", title: "Ürün & Patent Lideri", team: "Ürün & Patent", skills: %w[patent literatür regülasyon süreç] }
  ].freeze

  def self.run!
    new.run!
  end

  def self.reset!
    ActiveRecord::Base.connection.truncate_tables(*APP_TABLES)
    result = run!
    Agent.ensure_system_default!
    result
  end

  def run!
    ActiveRecord::Base.transaction do
      create_users
      seed_edge_ai_prototype
      seed_model_accuracy_research
      seed_telemetry_api_integration
    end
    { users: User.count, projects: Project.count, tasks: Task.count }
  end

  private

  def today
    @today ||= Date.current
  end

  def u(key)
    @users.fetch(key)
  end

  def create_users
    teams = TEAMS.index_with { |name| Team.find_or_create_by!(name: name) }
    @users = USERS.to_h do |attrs|
      user = User.find_or_create_by!(email: attrs[:email]) do |record|
        record.name = attrs[:name]
        record.title = attrs[:title]
        record.team = teams[attrs[:team]]
        record.skills = attrs[:skills]
        record.password = PASSWORD
      end
      [ attrs[:key], user ]
    end
  end

  def project(name, owner:, description:, color:, due_in:, members:)
    project = Project.find_or_create_by!(name: name, owner: owner) do |p|
      p.description = description
      p.color = color
      p.due_on = today + due_in
    end
    members.each { |key, role| project.ensure_member!(u(key), role: role) }
    project
  end

  def task(project, section_kind, title, assignee: nil, due_in: nil, priority: "medium", description: nil, parent: nil, completed: false, agent_kind: nil)
    section = project.section_of_kind(section_kind)
    project.tasks.find_or_create_by!(title: title, parent: parent) do |t|
      t.section = parent ? parent.section : section
      t.assignee = assignee && u(assignee)
      t.creator = project.owner
      t.due_on = due_in && today + due_in
      t.priority = priority
      t.description = description
      t.completed_at = completed ? Time.current - rand(1..48).hours : nil
      t.agent_executable = agent_kind.present?
      t.agent_kind = agent_kind
    end
  end

  def comment(task, author, body)
    task.comments.find_or_create_by!(author: u(author), body: body)
  end

  def log(project, task, actor, action, data = {})
    Activity.find_or_create_by!(project: project, task: task, actor: u(actor), action: action) do |a|
      a.data = data
      a.created_at = Time.current - rand(1..72).hours
    end
  end

  def seed_edge_ai_prototype
    p = project("Edge AI Sensör Prototipi v2 - Ar-Ge Fazı",
      owner: u(:deniz), color: "#65a30d", due_in: 21,
      description: "Endüstriyel kestirimci bakım için düşük güç tüketimli uç yapay zeka (Edge AI) sensör prototipinin model kuantizasyonu, laboratuvar doğrulaması ve hibe dokümantasyonu.",
      members: { ece: "member", mert: "member", selin: "member", burak: "admin", zeynep: "member" })

    t1 = task(p, "done", "Literatür taraması ve mevcut model benchmark verisini çıkar", assignee: :mert, due_in: -5, priority: "high", completed: true,
      description: "Uç cihazlarda çalışan anomali tespiti modelleri için çıkarım gecikmesi (ms), RAM kullanımı ve F1-skor karşılaştırması.")
    t2 = task(p, "doing", "INT8 kuantizasyon doğruluk ve gecikme analizi (-%35 gecikme hedefi)", assignee: :mert, due_in: 0, priority: "urgent",
      description: "FP16 temel model ile INT8 kuantize modelin sensör veri seti üzerindeki doğruluk kaybı ve güç tüketimi karşılaştırması.")
    t3 = task(p, "todo", "Laboratuvar 72 saat stres ve termal test planı taslağı", assignee: :ece, due_in: 2, priority: "high",
      description: "Analiz sonuçlarına göre sıcaklık/titreşim profili, test senaryoları ve kabul eşikleri.")
    t4 = task(p, "todo", "TÜBİTAK 1501 ara dönem harcama kalemlerini onayla", assignee: :deniz, due_in: -1, priority: "high")
    t5 = task(p, "review", "Pilot sanayi iş ortaklarına Prototip v2 teknik özet duyurusu", assignee: :selin, due_in: 4, priority: "medium",
      description: "Pilot tesis mühendislerine gönderilecek teknik bülten: yeni sensör örnekleme frekansı ve kurulum gereksinimleri.")
    t6 = task(p, "todo", "Test laboratuvarı osiloskop ve sensör kalibrasyon envanter kontrolü", assignee: :burak, due_in: 6, priority: "medium")
    task(p, "todo", "Prototip v2 teknik risk ve patent ön araştırma (FTO) aksiyon listesi", assignee: :deniz, due_in: 8, priority: "low")

    t2.update!(depends_on: t1) unless t2.depends_on_id
    t3.update!(depends_on: t2) unless t3.depends_on_id

    task(p, "todo", "Gecikme (ms) ve güç tüketimi benchmark tablosu", assignee: :mert, parent: t2, completed: true)
    task(p, "todo", "Anomali sınıflarına göre F1-skor dağılımı", assignee: :mert, parent: t2)
    task(p, "todo", "Termal oda test sorumlusu ataması", assignee: :ece, parent: t3)
    task(p, "todo", "Ölçüm periyotları ve telemetri log kayıt protokolü", assignee: :ece, parent: t3)

    comment(t2, :deniz, "@Mert Kaya INT8 benchmark sonuçlarını perşembeye kadar paylaşabilir misin? Laboratuvar test planı buna bağlı.")
    comment(t2, :mert, "Gecikme ve güç tablosu hazır, anomali sınıflarına göre F1 dağılımını bugün bitiriyorum.")
    comment(t5, :zeynep, "Örnekleme frekansını 2 kHz olarak vurgulayalım, pilot tesislerden en çok gelen soru buydu.")

    log(p, t1, :mert, "task_completed", { title: t1.title })
    log(p, t2, :deniz, "task_assigned", { assignee: "Mert Kaya" })
    log(p, t5, :selin, "task_moved", { from: "Devam ediyor", to: "İncelemede" })

    Notification.find_or_create_by!(user: u(:deniz), actor: u(:mert), task: t2, kind: "commented") do |n|
      n.project = p
      n.message = "Mert Kaya yorum yaptı: #{t2.title}"
    end
    Notification.find_or_create_by!(user: u(:deniz), actor: u(:zeynep), task: t5, kind: "mentioned") do |n|
      n.project = p
      n.message = "Zeynep Aydın sizi bir göreve ekledi: #{t5.title}"
    end
    [ t3, t4, t6 ]
  end

  def seed_model_accuracy_research
    p = project("Anomali Tahminleme Modeli Doğruluk İyileştirme",
      owner: u(:zeynep), color: "#0d9488", due_in: 35,
      description: "Üretim hattı titreşim verilerinde yanlış pozitif (false-positive) alarm oranını %8'den %3'ün altına indirmek.",
      members: { deniz: "admin", mert: "member", selin: "member" })

    task(p, "done", "Yanlış pozitif alarm üreten sinyal desenlerini sınıflandır", assignee: :mert, due_in: -7, completed: true, priority: "high")
    task(p, "doing", "Aktif öğrenme (active learning) veri etiketleme pilotu", assignee: :zeynep, due_in: 3, priority: "high")
    task(p, "todo", "Özellik mühendisliği ve veri kayması (data drift) analizi", assignee: :mert, due_in: 5)
    task(p, "todo", "Üniversite ortak veri seti paylaşım protokolleri listesi", assignee: :deniz, due_in: 1, priority: "medium")
    task(p, "review", "Pilot saha mühendisleri teknik geri bildirim anketi soruları", assignee: :selin, due_in: 2)
  end

  def seed_telemetry_api_integration
    p = project("Sensör Telemetri & Deney Platformu API Entegrasyonu",
      owner: u(:burak), color: "#2563eb", due_in: 28,
      description: "Gömülü Edge AI sensörlerinden gelen zaman serisi telemetri ve deney loglarının merkezi Ar-Ge veri platformuna bağlanması.",
      members: { deniz: "admin", mert: "member" })

    task(p, "done", "Telemetri uç nokta envanteri ve mTLS yetkilendirme yöntemi", assignee: :burak, due_in: -3, completed: true)
    task(p, "doing", "Gerçek zamanlı deney akışı webhook alıcısı", assignee: :burak, due_in: 4, priority: "high")
    task(p, "todo", "Zaman serisi veri senkronizasyonu hata senaryoları", assignee: :burak, due_in: 9)
    task(p, "todo", "Deney platformu geçişi için Ar-Ge güvenlik onayı", assignee: :deniz, due_in: 0, priority: "urgent")
  end
end
