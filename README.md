# Inception Projesi Tam Dokümantasyonu (Sıfırdan Docker Öğrenenler İçin)

Bu doküman, Docker'ı hiç bilmeyen birinin bu projeyi (MariaDB + WordPress (PHP-FPM) + Nginx / SSL) tamamen anlayıp çalıştırabilmesi için hazırlandı. Sıfırdan kavramlar, dosya analizleri, çalışma mantığı, kurulum ve kullanım adımlarını içerir. Hiçbir detayı atlamamaya özen gösterildi.

---
## 1. Temel Kavramlar (Örneklerle)

### 1.1 Image (İmaj)
Bir konteynerin “şablonu / kalıbı”. Dockerfile kullanarak inşa edilir. Örnek: `FROM debian:bullseye` satırı Debian tabanını kullanacağımızı söyler.

### 1.2 Container (Konteyner)
Image'in çalışan instance'ıdır. Örnek: `docker ps` çıktısında `mariadb`, `wordpress`, `nginx` konteynerlerini görürsün.

### 1.3 Dockerfile Nedir?
Bir image'i nasıl inşa edeceğini adım adım tarif eden dosya. Tipik komutlar:
- `FROM`: Başlangıç tabanı
- `RUN`: Build aşamasında komut çalıştırma
- `COPY`: Dosya kopyalama
- `EXPOSE`: Konteyner içinde dinlenen portu belgeleme (otomatik yayınlamaz)
- `ENTRYPOINT`: Konteyner başlarken çalışacak ana süreç
- `CMD`: Varsayılan argümanlar / süreç (ENTRYPOINT yoksa ana komut)

### 1.4 docker-compose.yml
Birden fazla servisi tek YAML dosyasında tanımlar, ilişkilerini (bağımlılık, network, volume, env) yönetir.

### 1.5 Volume
Konteyner silinse bile verinin kaybolmaması için kullanılan kalıcı depolama. Bu projede named volume + host bind kombinasyonu kullanılıyor.

### 1.6 Network
Servislerin birbirine DNS isimleriyle (örn: `wordpress` → `mariadb`) ulaşmasını sağlar. Burada tek bridge network.

### 1.7 Environment Variable (Çevre Değişkeni)
Konfigürasyonların kod dışına taşınması. Örnek: `MYSQL_USER`, `WP_ADMIN_USR`. `.env` dosyasından yüklenir.

### 1.8 Entrypoint Script
Konteyner açılırken ilk çalışan özel script. Örnek: `mariadb.sh`, `create_wordpress.sh`, `nginx.sh`.

### 1.9 İdempotentlik
Scriptler tekrar çalıştığında “ikinci kez kurulum çöp olmasın” prensibi. Örnek: MariaDB scripti `CREATE DATABASE IF NOT EXISTS` kullanır. WordPress scripti ise her açılışta WordPress indiriyor (tam idempotent değil – geliştirilebilir).

### 1.10 Bağımlılıklar (`depends_on`)
Compose servisleri başlatma sırasını etkiler; sağlıklılık (healthcheck) kontrol etmez. Örnek: `wordpress` mariadb'ye, `nginx` wordpress'e bağlı.

### 1.11 Self-Signed SSL
Gerçek sertifika yerine test için projede runtime'da OpenSSL ile üretiliyor.

### 1.12 PHP-FPM
Nginx, PHP kodunu doğrudan çalıştırmaz; FastCGI üzerinden PHP-FPM sürecine (`wordpress:9000`) iletir.

---
## 2. Proje Mimarisi (Yüksek Seviye)

```
           ┌──────────┐        9000/TCP         ┌──────────────┐
   HTTPS   │  Nginx   │ ─────────────────────→  │  WordPress   │
 443/TCP   │ (SSL)    │                         │ (PHP-FPM)    │
           └────┬─────┘                          └─────┬────────┘
                │                                     │
                │ SQL 3306/TCP                        │ PHP wp-config.php
                │                                     │
           ┌────▼─────┐                              
           │ MariaDB  │  (Kalıcı veri: mysql volume)
           └──────────┘

Kalıcı Depo: /home/emsen/data/mysql  &  /home/emsen/data/wordpress (host bind)
```

---
## 3. Dosya / Servis Analizi (Satır Satır Mantık)

### 3.1 `docker-compose.yml` Önemli Kısımlar
```yaml
services:
  mariadb:
    build: ./requirements/mariadb
    volumes:
      - mariadb_data:/var/lib/mysql
    env_file: [.env]

  wordpress:
    build: ./requirements/wordpress
    depends_on: [mariadb]
    volumes:
      - wordpress_data:/var/www/html

  nginx:
    build: ./requirements/nginx
    depends_on: [wordpress]
    ports:
      - 443:443
    volumes:
      - wordpress_data:/var/www/html

volumes:
  mariadb_data:
    driver_opts:
      device: /home/emsen/data/mysql
  wordpress_data:
    driver_opts:
      device: /home/emsen/data/wordpress
```
Özet:
- Üç servis aynı network'te: DNS isimleri servis adları.
- `wordpress_data` hem WordPress hem Nginx'te paylaşılıyor (statik dosyalar, upload'lar, temalar).
- Port only Nginx dışarı açılmış: 443.
- `device` yolları Linux host path (Windows’ta uyarlama gerekecek – bkz. Bölüm 7.3).

### 3.2 MariaDB Dockerfile & Script
`requirements/mariadb/Dockerfile`:
- Taban: Debian Bullseye
- Yalnızca `mariadb-server` kuruluyor (daha minimal yapabilirsiniz – örn: `--no-install-recommends`).
- `my.cnf` özel konfig (dosya içeriği gösterilmemiş ama konumlandırılmış). Varsayılan path: `/etc/mysql/mariadb.conf.d/`.
- `mariadb.sh` entrypoint.

`mariadb.sh` kritik adımlar:
1. `mysqld_safe --skip-networking &` → Dış bağlantıyı geçici kapatır (ilk kurulum güvenliği için).
2. 5 sn bekleme → Sunucu ayağa kalkması için kaba bir yaklaşım (daha iyi yöntem: loop + socket kontrolü).
3. Root ile SQL komutları (env değişkenleriyle): DB oluştur, kullanıcı oluştur, root şifre ata, yetki ver.
4. Sunucuyu kapat, tekrar gerçek şekilde (`--bind-address=0.0.0.0`) başlat.

Notlar / İyileştirme Önerileri:
- `GRANT ALL PRIVILEGES ON *.*` fazla geniş. Sadece ilgili DB’ye kısıtlanabilir.
- Bekleme yerine `until mysqladmin ping` döngüsü daha sağlam olur.

### 3.3 WordPress Dockerfile & Script
Öne çıkanlar:
- Sury repository ile PHP 7.3 paketleri eklenmiş (PHP 7.3 EOL, güncel sürüme geçilebilir).
- WP-CLI indiriliyor (otomasyon için harika).
- PHP-FPM pool konfig (`www.conf`) değiştirilmiş: `listen = wordpress:9000` (container DNS adı sabit portta). Normalde `127.0.0.1:9000` ya da `/run/php/php7.3-fpm.sock` olur; burada dış erişim gerek çünkü Nginx ayrı konteyner.
- EntryPoint: `create_wordpress.sh`.

`create_wordpress.sh` adımları:
1. MariaDB hazır mı diye `nc -z mariadb 3306` ile döngü.
2. WordPress en güncel tar’ı indirip açıyor (her container restartında yeniden indirir – idempotent değil; çözüm: `if [ ! -f wp-config.php ]` koşulu eklemek).
3. `wp-config.php` şablon değiştirme (`sed` ile env değişkenlerini yerleştirme).
4. `wp core install` (site title, admin kullanıcı).
5. Ek yazar kullanıcı oluşturma (`author` role).
6. Tema aktif etme + birkaç ayar.

### 3.4 Nginx Dockerfile & Script
- Nginx + OpenSSL kuruluyor.
- SSL dosyaları runtime’da `nginx.sh` ile oluşturuluyor (eğer yoksa).
- `nginx.conf` içinde FastCGI yapılandırması:
  - `fastcgi_pass wordpress:9000` → PHP-FPM upstream.
  - `try_files` WordPress friendly URL desteği.
  - Self-signed sertifikalar: `/etc/nginx/ssl/nginx.crt/key`.

Hata / Dikkat Noktası:
- `ENTRYPOINT ["var/www/nginx.sh"]` → ÖNDE `/` yok; doğru path `/var/www/nginx.sh` olmalı. Şu an çalışmayabilir. Düzeltme önerisi: `ENTRYPOINT ["/var/www/nginx.sh"]`.
- `CMD ["nginx", "-g", "daemon off;"]` ile foreground çalışma (doğru yaklaşım).

### 3.5 Makefile
Hedefler:
- `all`: Klasörleri oluşturup `docker-compose up -d --build`
- `down`: Servisleri kapatır.
- `clean`: Tüm volume & container & orphan & image temizliği (agresif – production’da tehlikeli).
- `re`: clean + all.

Not: Mutlak path `/home/emsen/...` Windows’ta yoksa hata verir.

---
## 4. Çevre Değişkenleri (.env Örneği)
Depoda `.env` yok; kendin oluşturmalısın. Önerilen içerik:
```
MYSQL_DATABASE=wordpress
MYSQL_USER=wpuser
MYSQL_PASSWORD=wpuserpass
MYSQL_ROOT_PASSWORD=rootpass123
MYSQL_HOSTNAME=mariadb

WP_TITLE=MyLocalBlog
WP_ADMIN_USR=admin
WP_ADMIN_PWD=adminStrong123!
WP_ADMIN_EMAIL=admin@example.local

WP_USR=author1
WP_EMAIL=author1@example.local
WP_PWD=authorPass456!
```
Açıklamalar:
- `MYSQL_HOSTNAME` WordPress scriptinde `localhost` yerine geçiyor (compose servis adıyla eşleşmeli: `mariadb`).
- Şifreleri güçlü tut (harf + sayı + özel karakter).

---
## 5. Güvenlik Notları
- Self-signed SSL tarayıcı uyarı verir (normaldir). Üretimde Let’s Encrypt / ACME otomasyonu önerilir.
- MariaDB root’tan sonra herkese açık (`%`) kullanıcı. Sadece ilgili DB’ye yetki verilmeli: `GRANT ALL ON \`${MYSQL_DATABASE}\`.* TO ...`.
- WordPress scripti tekrar koşarsa yeni indirme yapar; plugin/tema güncellemeleri kaybolmaz (çünkü volume), ama gereksiz bandwidth.
- PHP 7.3 EOL: Güncel LTS (örn. 8.2) düşün.

---
## 6. Çalışma Sırası (Runtime Akışı)
1. Compose network ve named volume oluşturur.
2. MariaDB container build → entrypoint DB bootstrap → gerçek servis başlar.
3. WordPress build → MariaDB gelene kadar bekler → WordPress indirir → config yaratır → site ve kullanıcıları kurar → PHP-FPM 9000 portunda dinler.
4. Nginx build → SSL yoksa sertifika üretir → 443 portunda istekleri alır → `.php` isteklerini FastCGI ile WordPress’e iletir.

---
## 7. Kurulum ve Kullanım (Usage)

### 7.1 Ön Koşullar
- Docker Engine + Docker Compose (Docker Desktop yeterli)
- (İsteğe bağlı) GNU Make (Windows’ta yoksa komutlar manuel çalıştırılır)
- (Önerilen) WSL2 (Linux path uyumu için)

### 7.2 Depoyu Alma
```
git clone <repo-url>
cd inception
```

### 7.3 Volume Yolunu Windows’a Uyumlu Yapma
Şu an `device: /home/emsen/data/...` kullanıyor. Seçenekler:
1. WSL’de `/home/emsen` altında dizinleri oluştur (orijinal gibi).
2. Windows native path kullan (örnek değişiklik):
```yaml
volumes:
  mariadb_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: C:/Users/emres/Desktop/inception-emre/data/mysql
  wordpress_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: C:/Users/emres/Desktop/inception-emre/data/wordpress
```
3. En kolay (eğitim için): Driver_opts kaldır, sadece named volume bırak:
```yaml
volumes:
  mariadb_data:
  wordpress_data:
```
Bu durumda Docker default volume path’inde saklar (persist eder).

### 7.4 .env Dosyasını Oluştur
```
copy con .env
<içeriği yapıştır>  (Windows PowerShell için alternatif: notepad .env)
```

### 7.5 Build & Başlatma
PowerShell:
```
docker compose -f srcs/docker-compose.yml up -d --build
```
Make kullanmak istersen (Linux/WSL):
```
make
```

### 7.6 Siteye Erişim
Nginx `server_name emsen.42.fr` bekliyor. Hosts dosyasına kayıt ekle:

Windows hosts dosyası (Yönetici Notepad ile aç): `C:\Windows\System32\drivers\etc\hosts`
Satır ekle:
```
127.0.0.1    emsen.42.fr
```
Sonra tarayıcıdan: `https://emsen.42.fr` (sertifika uyarısını geç).

### 7.7 Log ve Durum Kontrolü
```
docker compose -f srcs/docker-compose.yml ps
docker logs mariadb
docker logs wordpress
docker logs nginx
```

### 7.8 Servisleri Durdurma / Temizleme
```
docker compose -f srcs/docker-compose.yml down
docker compose -f srcs/docker-compose.yml down -v --remove-orphans
```
Tüm imajları da silmek (agresif):
```
docker rmi -f (docker images -q)
```

### 7.9 Şifre Değiştirme
Admin şifresi değiştir:
```
docker exec -it wordpress wp user update admin --user_pass="YeniSifre123!" --allow-root
```

### 7.10 WordPress CLI Ek Örnekler
```
docker exec -it wordpress wp plugin list --allow-root
docker exec -it wordpress wp theme list --allow-root
docker exec -it wordpress wp post create --post_title="Merhaba" --post_content="İlk yazım" --post_status=publish --allow-root
```

---
## 8. Sorun Giderme (Troubleshooting)
| Belirti | Olası Sebep | Çözüm |
|---------|-------------|-------|
| `mariadb` kapanıyor | Yanlış env değişkeni / disk izinleri | Volume yol izinlerini ve `.env`'i kontrol et |
| WordPress sonsuz bekliyor | MariaDB açılmadı | `docker logs mariadb` bak; path & root şifresi |
| `nginx` 502 Bad Gateway | PHP-FPM başlatılmadı | `docker logs wordpress` / `listen` adresini doğrula |
| Sertifika uyarısı | Self-signed normal | Üretimde Let’s Encrypt kur |
| Domain açılmıyor | hosts kaydı yok | Hosts dosyasını ekle / DNS flush |

DNS flush (Windows):
```
ipconfig /flushdns
```

---
## 9. İyileştirme Fikirleri
- `ENTRYPOINT ["/var/www/nginx.sh"]` düzelt.
- WordPress scriptine: `if [ ! -f wp-config.php ]; then ... fi`
- Healthcheck ekle (MariaDB & PHP-FPM).
- MariaDB yetki kapsamını daralt.
- Çok aşamalı Dockerfile ile daha ufak image.
- PHP sürümünü güncelle (örn. 8.2).
- Let’s Encrypt (caddy / certbot / acme.sh) otomasyonu.

---
## 10. Sıkça Sorulan Sorular (FAQ)
S: Neden PHP kodu Nginx içinde değil?
Y: Ayrı süreçler daha temiz ölçeklenir, FPM havuzu ayrı optimize edilir.

S: 443 dışında 80 portu niye yok?
Y: Proje direkt HTTPS’e yöneliyor; istersen 80 ekleyip redirect kuralı koyabilirsin.

S: Verilerim neden silinmiyor?
Y: Volume kalıcıdır; `docker volume rm` ile silinebilir (dikkat!).

S: `depends_on` yeterli mi?
Y: Hayır; servis “hazır” garantisi vermez. WordPress scripti ayrıca port kontrolü yapıyor.

---
## 11. Hızlı Özet (Cheat Sheet)
```
# Başlat
docker compose -f srcs/docker-compose.yml up -d --build

# Durum
docker compose -f srcs/docker-compose.yml ps

# Loglar
docker logs wordpress -f

# Durdur
docker compose -f srcs/docker-compose.yml down

# Tam temizlik
docker compose -f srcs/docker-compose.yml down -v --remove-orphans
docker rmi -f (docker images -q)
```

---
## 12. Son Söz
Bu proje, container orkestrasyonunun temel taşlarını (veritabanı + uygulama + reverse proxy/SSL) gösteren iyi bir başlangıç. Kavramları sindirdikten sonra sıradaki adımlar: cache (Redis), CDN, ölçekleme (replicas), monitoring (Prometheus + Grafana), secret yönetimi (Docker secrets / Vault).

İyi çalışmalar! Soruların olursa dokümana yeni bölümler eklenebilir.
