# EE-bali — Admin Manual

Инструкция администратора интернет-магазина косметики EE-bali: запуск, перезапуск, логи и проверки.
Все команды выполняются из корня репозитория (там, где лежит `docker-compose.yml`).

## 1. Как устроена система

```
Браузер ──HTTPS :443──►  nginx  ──►  app1 (PrestaShop + Apache) ─┐
         (HTTP :80 → 301 на HTTPS)  └►  app2 (PrestaShop + Apache) ─┴─►  db (MariaDB)
                                          │                                 │
                                    том psdata (общие файлы)          том db_data
```

| Сервис | Контейнер | Назначение |
|---|---|---|
| `nginx` | `ee-bali-nginx` | Единственная публичная точка входа. Терминирует HTTPS, распределяет запросы между `app1` и `app2` (`least_conn`), при сбое инстанса прозрачно переключает запрос на второй. |
| `app1`, `app2` | `ee-bali-app1`, `ee-bali-app2` | Два одинаковых экземпляра магазина (готовый образ PrestaShop 8 + Apache). Используют общий том `psdata` (код, модули, картинки товаров, конфигурация) и одну БД. |
| `db` | — | MariaDB 10.11: товары, заказы, клиенты. Порт наружу не публикуется, доступна только приложениям. |

Сети: `frontend` (nginx ↔ приложения) и `backend` (приложения ↔ БД, `internal`: из неё нет выхода в интернет).
Тома: `psdata` (файлы магазина) и `db_data` (данные БД) — **это единственные места с данными**, их нужно бэкапить.

Сессии клиентов PrestaShop хранит в зашифрованных cookie, поэтому «липкие» сессии на балансировщике не нужны: любой инстанс обслужит любой запрос.

## 2. Требования

- Linux-сервер (или ПК) с Docker Engine и плагином Docker Compose v2 (`docker compose version`).
- Свободные порты **80** и **443**.
- 2 ГБ RAM и 5 ГБ диска минимум (для демо), доступ в интернет для скачивания образов.
- Для боевого домена: DNS-запись `A`, указывающая на сервер, и открытые 80/443 в файрволе.

## 3. Первый запуск

```bash
# 1. Секреты и настройки
cp .env.example .env
chmod 600 .env
nano .env        # заполнить DB_PASSWD, DB_ROOT_PASSWD, ADMIN_PASSWD, PS_DOMAIN, PS_FOLDER_ADMIN
```

Пароли генерируйте так (без спецсимволов, которые ломают `.env`):
`openssl rand -base64 24 | tr -d '/+=' | cut -c1-24`

```bash
# 2. Сертификат для HTTPS (самоподписанный, для демо; боевой — см. раздел 8)
./scripts/gen-selfsigned-cert.sh localhost        # подставьте значение PS_DOMAIN

# 3. Запуск всей системы
docker compose up -d

# 4. Следим за установкой магазина (первый раз — 3–10 минут)
docker compose logs -f app1
```

Что происходит: стартует `db` → `app1` устанавливает PrestaShop в БД и общий том → `app2` стартует, когда `app1` стал `healthy` → последним стартует `nginx`. Пока `app1` в статусе `starting`, это нормально.

```bash
# 5. Убедиться, что всё поднялось
docker compose ps          # у всех сервисов должно быть: running (healthy)
```

**6. После успешной установки** отключите автоустановку, чтобы она не запускалась при каждом пересоздании `app1`:

```bash
sed -i 's/^PS_INSTALL_AUTO=.*/PS_INSTALL_AUTO=0/' .env
docker compose up -d app1
```

(`PS_ERASE_DB=0` задан в compose, поэтому данные БД приложение не стирает ни при каких перезапусках.)

## 4. Адреса и доступ

| Что | Адрес |
|---|---|
| Магазин | `https://<PS_DOMAIN>/` |
| Админка магазина | `https://<PS_DOMAIN>/<PS_FOLDER_ADMIN>/` (логин `ADMIN_MAIL`, пароль `ADMIN_PASSWD` из `.env`) |
| Проверка nginx | `http://<PS_DOMAIN>/nginx-health` → `ok` |

С самоподписанным сертификатом браузер покажет предупреждение — подтвердите исключение. Для `curl` используйте ключ `-k`.

Если домен изменился после установки: `PS_DOMAIN` в `.env` влияет только на установку. Новый адрес задаётся в админке: *Shop Parameters → Traffic & SEO → SEO & URLs → Set shop URL*.

## 5. Ежедневное управление

### Статус и ресурсы
```bash
docker compose ps                  # состояние и health всех сервисов
docker stats --no-stream           # CPU/RAM по контейнерам
docker system df                   # место под образы, тома, логи
```

### Остановка и запуск
```bash
docker compose stop                # остановить всё, данные сохраняются
docker compose start               # запустить остановленное
docker compose up -d               # создать/обновить и запустить всё (идемпотентно)
docker compose down                # удалить контейнеры и сети, ТОМА (данные) остаются
```
> Никогда не используйте `docker compose down -v` на рабочей системе — флаг `-v` удаляет тома, то есть **базу и файлы магазина**.

### Перезапуск
```bash
docker compose restart nginx       # только балансировщик
docker compose restart app1        # один инстанс (магазин работает на app2)
docker compose restart             # всё сразу (магазин недоступен на время старта)
```

**Перезапуск без простоя (по очереди):**
```bash
docker compose restart app1
until [ "$(docker inspect -f '{{.State.Health.Status}}' ee-bali-app1)" = healthy ]; do sleep 3; done
docker compose restart app2
```
Пока перезапускается один инстанс, `nginx` отправляет запросы на второй.

### Изменение конфигурации
- **`.env`** (пароли приложения, домен, образы): `docker compose up -d` пересоздаст затронутые контейнеры.
  Исключение — пароли БД: MariaDB читает `DB_PASSWD`/`DB_ROOT_PASSWD` только при первой инициализации тома. Смена в `.env` без смены в самой БД даст `Access denied` (см. раздел 10).
- **`nginx/nginx.conf`**: проверить и применить без простоя:
  ```bash
  docker compose exec nginx nginx -t           # проверка синтаксиса
  docker compose exec nginx nginx -s reload    # применить
  ```
- **Сертификаты** (`certs/`): после замены файлов — `docker compose exec nginx nginx -s reload`.

### Обновление образов
```bash
docker compose pull                # скачать образы с теми тегами, что указаны в .env
docker compose up -d --no-deps app1   # дождаться healthy
docker compose up -d --no-deps app2
docker compose up -d --no-deps nginx
```
Важно: файлы PrestaShop лежат в томе `psdata`, поэтому новый образ **не обновляет код уже установленного магазина**. Версию магазина обновляют штатными средствами PrestaShop (модуль 1-Click Upgrade) — предварительно сделайте бэкап (раздел 9). Через `pull` обновляются система, PHP/Apache и nginx.

## 6. Логи

Логи всех контейнеров пишутся в stdout/stderr и хранятся Docker с ротацией: **5 файлов по 10 МБ на сервис**. Время в логах — UTC.

```bash
docker compose logs -f --tail=100              # все сервисы в реальном времени
docker compose logs -f nginx                   # только nginx (access + error)
docker compose logs --since 30m app1 app2      # приложения за последние 30 минут
docker compose logs --no-color nginx > /tmp/nginx.log   # выгрузка в файл
```

Формат access-лога nginx содержит поля для разбора:
`upstream=<ip:порт>` — какой инстанс ответил, `ust=` — его HTTP-статус, `urt=` — время ответа инстанса, `rt=` — полное время запроса.

Полезные выборки:
```bash
docker compose logs nginx | grep -E '" 5[0-9]{2} '        # ответы 5xx
docker compose logs nginx | grep -o 'upstream=[0-9.:]*' | sort | uniq -c   # распределение запросов по инстансам
docker compose logs nginx | grep -E '\[(error|crit|emerg)\]'               # ошибки nginx
docker compose logs db | grep -iE 'error|warn'                             # ошибки БД
```

Журналы самого PrestaShop (ошибки PHP, исключения): `docker compose exec app1 ls /var/www/html/var/logs` и админка → *Advanced Parameters → Logs*.

## 7. Проверки

### 7.1. Чек-лист «система здорова» (1 минута)

| № | Проверка | Команда | Ожидаемый результат |
|---|---|---|---|
| 1 | Контейнеры | `docker compose ps` | `db`, `app1`, `app2`, `nginx` — `running (healthy)` |
| 2 | HTTP → HTTPS | `curl -sI http://localhost/ \| head -1` | `HTTP/1.1 301 Moved Permanently` |
| 3 | Магазин по HTTPS | `curl -skI https://localhost/ \| head -1` | `HTTP/2 200` (или `301/302` на канонический адрес) |
| 4 | Оба инстанса в работе | `for i in $(seq 10); do curl -sk -o /dev/null -D - https://localhost/ \| grep -i '^x-upstream'; done` | в ответах встречаются **два разных** адреса |
| 5 | Каждый инстанс отвечает | `docker compose exec app1 curl -sI http://localhost/ \| head -1` (то же для `app2`) | `HTTP/1.1 200` / `30x` |
| 6 | БД жива | `docker compose exec db healthcheck.sh --connect --innodb_initialized; echo $?` | `0` |
| 7 | Данные на месте | `docker compose exec db sh -c 'mariadb -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" "$MARIADB_DATABASE" -e "SELECT COUNT(*) AS products FROM ps_product;"'` | число товаров (при `DB_PREFIX` ≠ `ps_` подставьте свой префикс) |
| 8 | Конфиг nginx | `docker compose exec nginx nginx -t` | `syntax is ok` / `test is successful` |
| 9 | Срок сертификата | `echo \| openssl s_client -connect localhost:443 -servername localhost 2>/dev/null \| openssl x509 -noout -subject -dates` | `notAfter` не ближе 14 дней |
| 10 | Место на диске | `df -h /var/lib/docker; docker system df` | свободно > 20 % |

Вместо `localhost` подставьте ваш `PS_DOMAIN`. Для проверки 4 на сервере с настоящим доменом `-k` не нужен.

### 7.2. Проверка отказоустойчивости (для демо)

Цель: при остановке одного инстанса магазин продолжает отвечать.

```bash
# Окно 1: непрерывные запросы раз в секунду, печатаем код ответа и инстанс
while true; do curl -sk -o /dev/null -w '%{http_code}\n' -D - https://localhost/ | grep -iE '^x-upstream|^[0-9]{3}$' | paste -sd' '; sleep 1; done

# Окно 2:
docker compose stop app1       # в окне 1 остаётся только адрес app2, коды 200/30x, без 502/503
docker compose start app1      # через ~15–60 с в окне 1 снова появляются оба адреса
docker compose stop app2       # то же в обратную сторону
docker compose start app2
```
Также можно остановить инстанс во время открытой страницы каталога в браузере: следующий клик обслужит второй инстанс. Отдельно проверьте, что после `docker compose restart nginx` и `docker compose stop app1` + `docker compose restart nginx` система поднимается (nginx стартует даже при выключенном инстансе).

> Что покрывает защита: падение/остановку/перезапуск **одного приложения**. Падение сервера целиком, сервиса `db` или `nginx` она не покрывает — для БД нужны репликация/HA-план и бэкапы (раздел 9).

## 8. HTTPS-сертификаты

### 8.1. Самоподписанный (разработка, демо)
`./scripts/gen-selfsigned-cert.sh <домен или IP> [дней]` → создаёт `certs/fullchain.pem` и `certs/privkey.pem`. Затем `docker compose up -d` (или `nginx -s reload`, если nginx уже запущен). Скрипт не перезаписывает существующий сертификат — удалите файлы `certs/*.pem` вручную.

### 8.2. Let's Encrypt (боевой домен)
Условия: `PS_DOMAIN` указывает на ваш сервер, порт 80 доступен из интернета, nginx уже запущен (он отдаёт проверочные файлы из `certbot-www/`).

```bash
# Выпуск (подставьте домен и e-mail)
docker run --rm \
  -v "$PWD/certs-le:/etc/letsencrypt" \
  -v "$PWD/certbot-www:/var/www/certbot" \
  certbot/certbot certonly --webroot -w /var/www/certbot \
  -d shop.example.ee --email admin@example.ee --agree-tos --no-eff-email

# Подставить в nginx (cp -L разыменовывает симлинки certbot)
cp -L certs-le/live/shop.example.ee/fullchain.pem certs/fullchain.pem
cp -L certs-le/live/shop.example.ee/privkey.pem   certs/privkey.pem
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```

Продление (сертификат живёт 90 дней; запускать раз в неделю по cron, обновляется только при сроке < 30 дней):
```bash
docker run --rm -v "$PWD/certs-le:/etc/letsencrypt" -v "$PWD/certbot-www:/var/www/certbot" certbot/certbot renew --webroot -w /var/www/certbot \
 && cp -L certs-le/live/shop.example.ee/fullchain.pem certs/fullchain.pem \
 && cp -L certs-le/live/shop.example.ee/privkey.pem certs/privkey.pem \
 && docker compose exec nginx nginx -s reload
```
После того как настоящий сертификат работает, включите HSTS: раскомментируйте строку `Strict-Transport-Security` в `nginx/nginx.conf` и выполните `nginx -t` + `nginx -s reload`. Также удалите строку `add_header X-Upstream ...` (она нужна только для демо).

## 9. Резервное копирование и восстановление (ручное)

Автоматическое резервное копирование и HA-план ведёт Database Manager; ниже — ручные команды, которые всегда под рукой. Бэкапить нужно **оба** тома: БД и файлы магазина.

```bash
mkdir -p backups
STAMP=$(date +%F_%H%M)

# База данных (консистентный дамп без остановки магазина)
docker compose exec -T db sh -c 'exec mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" --single-transaction --routines --databases "$MARIADB_DATABASE"' \
  | gzip > "backups/db_$STAMP.sql.gz"

# Файлы магазина (картинки товаров, модули, конфиг)
docker run --rm -v ee-bali_psdata:/data:ro -v "$PWD/backups:/backup" alpine \
  tar czf "/backup/psdata_$STAMP.tgz" -C /data .

ls -lh backups/
```

**Восстановление БД** (замещает текущие данные!):
```bash
gunzip -c backups/db_<метка>.sql.gz | docker compose exec -T db sh -c 'exec mariadb -uroot -p"$MARIADB_ROOT_PASSWORD"'
docker compose restart app1 app2
```

**Восстановление файлов магазина:**
```bash
docker compose stop app1 app2 nginx
docker run --rm -v ee-bali_psdata:/data -v "$PWD/backups:/backup" alpine \
  sh -c 'rm -rf /data/* /data/.[!.]* 2>/dev/null; tar xzf /backup/psdata_<метка>.tgz -C /data'
docker compose up -d
```

**Обязательно проверьте бэкап хотя бы один раз:** разверните его на копии (другая папка/проект) и убедитесь, что магазин открывается и в каталоге есть товары. Храните копии вне сервера.

## 10. Диагностика проблем

| Симптом | Вероятная причина | Что делать |
|---|---|---|
| `docker compose up` пишет `required variable ... is missing` | не заполнен `.env` | заполнить `DB_PASSWD`, `DB_ROOT_PASSWD`, `ADMIN_PASSWD` |
| `nginx` в рестартах, в логах `cannot load certificate` | нет файлов в `certs/` | `./scripts/gen-selfsigned-cert.sh <домен>` или раздел 8.2 |
| `Bind for 0.0.0.0:443 failed: port is already allocated` | порт занят (Apache/Nginx на хосте) | остановить стороннюю службу: `sudo ss -ltnp \| grep -E ':80\|:443'` |
| Браузер: `502 Bad Gateway` | оба инстанса недоступны | `docker compose ps`; `docker compose logs --tail=50 app1 app2` |
| `app1` долго `starting` | идёт установка; либо БД недоступна/неверный пароль | `docker compose logs -f app1`; ждать до 10 минут; проверить `docker compose ps db` |
| `app1` стал `unhealthy` | установка завершилась ошибкой (нет сети для языкового пакета, неверные данные БД) | см. `logs app1`; при `PS_LANGUAGE`≠`en` попробовать `en`; затем `docker compose up -d app1` |
| `Access denied for user` после смены пароля в `.env` | MariaDB применяет пароли только при создании тома | вернуть старый пароль в `.env` **или** сменить в БД: `docker compose exec db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e "ALTER USER \"$MARIADB_USER\"@\"%\" IDENTIFIED BY \"НОВЫЙ\";"'`, затем прописать тот же пароль в `.env` и выполнить `docker compose up -d` |
| Бесконечные редиректы / страница без стилей / `http://`-ссылки | PrestaShop не видит HTTPS | проверить, что смонтирован `apache/behind-proxy.conf` (`docker compose exec app1 cat /etc/apache2/conf-enabled/behind-proxy.conf`) и в админке включено *Enable SSL* и *on all pages* |
| Магазин открывается, но ссылки ведут на `localhost` / чужой домен | при установке указан другой `PS_DOMAIN` | *Shop Parameters → Traffic & SEO → SEO & URLs → Set shop URL* |
| `413 Request Entity Too Large` | файл больше 64 МБ | увеличить `client_max_body_size` в `nginx.conf`, `nginx -s reload` (и `upload_max_filesize` в PHP) |
| Все запросы идут на один инстанс | второй не `healthy` или выпал из пула (`max_fails`) | `docker compose ps`; `logs nginx \| grep -i upstream` |
| `nginx: [emerg] unknown directive "http2"` / `invalid parameter "resolve"` | образ nginx старше 1.27.3 | в `.env` указать `NGINX_IMAGE=nginx:1.28-alpine` или новее |
| Ничего не помогло | — | `docker compose logs --since 15m > /tmp/ee-bali.log` и передать лог разработчикам |

## 11. Полный сброс (опасно: удаляет данные)

Используйте только на тестовой среде или после проверенного бэкапа.
```bash
docker compose down -v          # контейнеры, сети и ТОМА (БД и файлы магазина)
docker compose up -d            # чистая установка заново (PS_INSTALL_AUTO=1 в .env)
```

## 12. Чек-лист безопасности

- [ ] `.env` не в Git (в `.gitignore`), права `600`, пароли уникальные и длинные.
- [ ] Наружу открыты только 80 и 443; порт БД не публикуется (так настроено в compose).
- [ ] Боевой домен работает с сертификатом Let's Encrypt, включён HSTS, срок сертификата отслеживается.
- [ ] Папки админки и установщика переименованы (`PS_FOLDER_ADMIN`, `PS_FOLDER_INSTALL`); `PS_DEV_MODE=0`.
- [ ] Удалена демо-строка `X-Upstream` из `nginx.conf` на боевом сервере.
- [ ] Образы зафиксированы по тегам (не `latest`), обновления ставятся по разделу 5 после бэкапа.
- [ ] Бэкапы БД и `psdata` делаются регулярно, хранятся вне сервера, восстановление проверено.
- [ ] Пароль администратора магазина изменён с первоначального; включена двухфакторная защита, если доступна.

## Приложение. Файлы репозитория

| Файл | Назначение |
|---|---|
| `docker-compose.yml` | описание сервисов, сетей и томов |
| `.env.example` | шаблон настроек (копируется в `.env`) |
| `nginx/nginx.conf` | HTTPS, балансировка `app1`/`app2`, failover, логи |
| `apache/behind-proxy.conf` | сообщает PrestaShop, что снаружи используется HTTPS |
| `scripts/gen-selfsigned-cert.sh` | самоподписанный сертификат для демо |
| `certs/` | `fullchain.pem`, `privkey.pem` (не коммитятся) |
| `certbot-www/` | папка проверки домена Let's Encrypt |
| `backups/` | ручные бэкапы (не коммитятся) |
