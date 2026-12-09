```markdown
# EE-bali — Admin Manual

EE-bali kosmeetika-veebipoe administraatori juhend: käivitamine, taaskäivitamine, logid ja kontrollid.
Kõik käsud käivitatakse hoidla juurkaustast (seal, kus asub `docker-compose.yml`).

## 1. Kuidas süsteem on üles ehitatud


```

Brauser ──HTTPS :443──►  nginx  ──►  app1 (PrestaShop + Apache) ─┐
(HTTP :80 → 301 HTTPS-ile) └►  app2 (PrestaShop + Apache) ─┴─►  db (MariaDB)
│                                 │
maht psdata (ühised failid)      maht db_data

```

| Teenus | Konteiner | Otstarve |
|---|---|---|
| `nginx` | `ee-bali-nginx` | Ainus avalik sisenemispunkt. Termindeerib HTTPS-i, jaotab päringuid `app1` ja `app2` vahel (`least_conn`), ühe eksemplari tõrke korral suunab päringu läbipaistvalt teisele. |
| `app1`, `app2` | `ee-bali-app1`, `ee-bali-app2` | Kaks identset poe eksemplari (valmis tõmmis PrestaShop 8 + Apache). Kasutavad ühist mahtu `psdata` (kood, moodulid, tootepildid, seadistus) ja ühte andmebaasi. |
| `db` | — | MariaDB 10.11: tooted, tellimused, kliendid. Porti väljapoole ei avaldata, ligipääs on ainult rakendustel. |

Võrgud: `frontend` (nginx ↔ rakendused) ja `backend` (rakendused ↔ andmebaas, `internal`: sellest puudub väljapääs internetti).
Mahud: `psdata` (poe failid) ja `db_data` (andmebaasi andmed) — **need on ainsad andmeid sisaldavad kohad**, neid tuleb varundada.

PrestaShop hoiab klientide seansse krüpteeritud küpsistes, seega pole koormusjaoturis „kleepuvaid“ seansse vaja: iga eksemplar teenindab iga päringut.

## 2. Nõuded

- Linuxi server (või arvuti) koos Docker Engine'i ja Docker Compose v2 pluginaga (`docker compose version`).
- Vabad pordid **80** ja **443**.
- Vähemalt 2 GB RAM-i ja 5 GB kettaruumi (demokeskkonna jaoks), internetiühendus tõmmiste allalaadimiseks.
- Toodangudomeeni jaoks: DNS-i `A`-kirje, mis osutab serverile, ning avatud pordid 80/443 tulemüüris.

## 3. Esimene käivitamine

```bash
# 1. Saladused ja seaded
cp .env.example .env
chmod 600 .env
nano .env        # täita DB_PASSWD, DB_ROOT_PASSWD, ADMIN_PASSWD, PS_DOMAIN, PS_FOLDER_ADMIN

```

Genereerige paroolid nii (ilma erimärkideta, mis rikuvad `.env` faili):
`openssl rand -base64 24 | tr -d '/+=' | cut -c1-24`

```bash
# 2. HTTPS-sertifikaat (iseallkirjastatud, demoks; toodangu jaoks vt jaotist 8)
./scripts/gen-selfsigned-cert.sh localhost        # asendage PS_DOMAIN väärtusega

# 3. Kogu süsteemi käivitamine
docker compose up -d

# 4. Poe paigaldamise jälgimine (esimesel korral 3–10 minutit)
docker compose logs -f app1

```

Mis toimub: käivitub `db` → `app1` paigaldab PrestaShopi andmebaasi ja ühisesse mahtu → `app2` käivitub, kui `app1` on muutunud `healthy` olekusse → viimasena käivitub `nginx`. Kuni `app1` on olekus `starting`, on see normaalne.

```bash
# 5. Veenduge, et kõik on üleval
docker compose ps          # kõigil teenustel peab olema: running (healthy)

```

**6. Pärast edukat paigaldamist** lülitage automaatpaigaldus välja, et see ei käivituks `app1` iga uuesti loomise korral:

```bash
sed -i 's/^PS_INSTALL_AUTO=.*/PS_INSTALL_AUTO=0/' .env
docker compose up -d app1

```

(`PS_ERASE_DB=0` on määratud compose-failis, seega ei kustuta rakendus andmebaasi andmeid ühegi taaskäivituse käigus.)

## 4. Aadressid ja ligipääs

| Mida | Aadress |
| --- | --- |
| Pood | `https://<PS_DOMAIN>/` |
| Poe administraatorivaade | `https://<PS_DOMAIN>/<PS_FOLDER_ADMIN>/` (kasutajanimi `ADMIN_MAIL`, parool `ADMIN_PASSWD` failist `.env`) |
| `nginx` kontroll | `http://<PS_DOMAIN>/nginx-health` → `ok` |

Iseallkirjastatud sertifikaadi korral kuvab brauser hoiatuse — kinnitage erand. `curl`-i puhul kasutage võtit `-k`.

Kui domeen muutus pärast paigaldamist: `PS_DOMAIN` failis `.env` mõjutab ainult paigaldamist. Uus aadress määratakse administraatorivaates: *Shop Parameters → Traffic & SEO → SEO & URLs → Set shop URL*.

## 5. Igapäevane haldus

### Olek ja ressursid

```bash
docker compose ps                  # kõigi teenuste olek ja health
docker stats --no-stream           # CPU/RAM konteinerite kaupa
docker system df                   # ruumikulu tõmmistele, mahtudele, logidele

```

### Peatamine ja käivitamine

```bash
docker compose stop                # peatab kõik, andmed säilivad
docker compose start               # käivitab peatatu
docker compose up -d               # loob/uuendab ja käivitab kõik (idempotentne)
docker compose down                # eemaldab konteinerid ja võrgud, MAHUD (andmed) jäävad alles

```

> Ärge kunagi kasutage töösüsteemis käsku `docker compose down -v` — lipp `-v` kustutab mahud ehk **andmebaasi ja poe failid**.

### Taaskäivitamine

```bash
docker compose restart nginx       # ainult koormusjaotur
docker compose restart app1        # üks eksemplar (pood töötab app2 peal)
docker compose restart             # kõik korraga (pood on käivitamise ajal kättesaamatu)

```

**Taaskäivitamine ilma katkestuseta (kordamööda):**

```bash
docker compose restart app1
until [ "$(docker inspect -f '{{.State.Health.Status}}' ee-bali-app1)" = healthy ]; do sleep 3; done
docker compose restart app2

```

Kuni üks eksemplar taaskäivitub, suunab `nginx` päringud teisele.

### Seadistuse muutmine

* **`.env`** (rakenduse paroolid, domeen, tõmmised): `docker compose up -d` loob mõjutatud konteinerid uuesti.
Erandiks on andmebaasi paroolid: MariaDB loeb `DB_PASSWD`/`DB_ROOT_PASSWD` väärtusi ainult mahu esmasel initsialiseerimisel. Muutmine failis `.env` ilma andmebaasis muutmata põhjustab vea `Access denied` (vt jaotist 10).
* **`nginx/nginx.conf`**: kontrollige ja rakendage ilma katkestuseta:
```bash
docker compose exec nginx nginx -t           # süntaksikontroll
docker compose exec nginx nginx -s reload    # rakendamine

```


* **Sertifikaadid** (`certs/`): pärast failide asendamist — `docker compose exec nginx nginx -s reload`.

### Tõmmiste uuendamine

```bash
docker compose pull                # laadib alla tõmmised `.env` failis määratud märgenditega
docker compose up -d --no-deps app1   # oodake kuni healthy
docker compose up -d --no-deps app2
docker compose up -d --no-deps nginx

```

Tähtis: PrestaShopi failid asuvad mahus `psdata`, seega ei uuenda uus tõmmis **juba paigaldatud poe koodi**. Poe versiooni uuendatakse PrestaShopi enda vahenditega (moodul 1-Click Upgrade) — tehke eelnevalt varukoopia (jaotis 9). `pull`-iga uuenevad süsteem, PHP/Apache ja nginx.

## 6. Logid

Kõigi konteinerite logid kirjutatakse stdout/stderr-i ja Docker hoiab neid rotatsiooniga: **5 faili suurusega 10 MB teenuse kohta**. Aeg logides on UTC.

```bash
docker compose logs -f --tail=100              # kõik teenused reaalajas
docker compose logs -f nginx                   # ainult nginx (access + error)
docker compose logs --since 30m app1 app2      # rakendused viimase 30 minuti jooksul
docker compose logs --no-color nginx > /tmp/nginx.log   # väljavõte faili

```

`nginx`-i access-logi vorming sisaldab analüüsivälju:
`upstream=<ip:port>` — milline eksemplar vastas, `ust=` — selle HTTP-olek, `urt=` — eksemplari vastamisaeg, `rt=` — päringu koguaeg.

Kasulikud päringud:

```bash
docker compose logs nginx | grep -E '" 5[0-9]{2} '        # 5xx vastused
docker compose logs nginx | grep -o 'upstream=[0-9.:]*' | sort | uniq -c   # päringute jaotus eksemplaride vahel
docker compose logs nginx | grep -E '[(error|crit|emerg)]'               # nginx-i vead
docker compose logs db | grep -iE 'error|warn'                             # andmebaasi vead

```

PrestaShopi enda logid (PHP vead, erandid): `docker compose exec app1 ls /var/www/html/var/logs` ja administraatorivaates → *Advanced Parameters → Logs*.

## 7. Kontrollid

### 7.1. Kiirkontroll „süsteem on terve“ (1 minut)

| Nr | Kontroll | Käsk | Oodatav tulemus |
| --- | --- | --- | --- |
| 1 | Konteinerid | `docker compose ps` | `db`, `app1`, `app2`, `nginx` — `running (healthy)` |
| 2 | HTTP → HTTPS | `curl -sI http://localhost/ | head -1` | `HTTP/1.1 301 Moved Permanently` |
| 3 | Pood HTTPS-i kaudu | `curl -skI https://localhost/ | head -1` | `HTTP/2 200` (või `301`/`302` kanoonilisele aadressile) |
| 4 | Mõlemad eksemplarid töös | `for i in $(seq 10); do curl -sk -o /dev/null -D - https://localhost/ | grep -i '^x-upstream'; done` | vastustes esineb **kaks erinevat** aadressi |
| 5 | Iga eksemplar vastab | `docker compose exec app1 curl -sI http://localhost/ | head -1` (sama `app2` jaoks) | `HTTP/1.1 200` / `30x` |
| 6 | Andmebaas elus | `docker compose exec db healthcheck.sh --connect --innodb_initialized; echo $?` | `0` |
| 7 | Andmed paigas | `docker compose exec db sh -c 'mariadb -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" "$MARIADB_DATABASE" -e "SELECT COUNT(*) AS products FROM ps_product;"'` | toodete arv (kui `DB_PREFIX` ≠ `ps_`, asendage oma eesliide) |
| 8 | `nginx` seadistus | `docker compose exec nginx nginx -t` | `syntax is ok` / `test is successful` |
| 9 | Sertifikaadi kehtivus | `echo | openssl s_client -connect localhost:443 -servername localhost 2>/dev/null | openssl x509 -noout -subject -dates` | `notAfter` vähemalt 14 päeva kaugusel |
| 10 | Kettaruum | `df -h /var/lib/docker; docker system df` | vaba ruumi > 20 % |

Asendage `localhost` oma `PS_DOMAIN` väärtusega. Kontrollis 4 pole päris domeeniga serveris `-k` vajalik.

### 7.2. Tõrketaluvuse kontroll (demoks)

Eesmärk: ühe eksemplari peatamisel jätkab pood vastamist.

```bash
# Aken 1: pidevad päringud kord sekundis, trükime vastuse koodi ja eksemplari
while true; do curl -sk -o /dev/null -w '%{http_code}\n' -D - https://localhost/ | grep -iE '^x-upstream|^[0-9]{3}$' | paste -sd' '; sleep 1; done

# Aken 2:
docker compose stop app1       # aknas 1 jääb alles ainult app2 aadress, koodid 200/30x, ilma 502/503-ta
docker compose start app1      # umbes 15–60 s pärast ilmuvad aknas 1 taas mõlemad aadressid
docker compose stop app2       # sama vastupidises suunas
docker compose start app2

```

Eksemplari võib peatada ka siis, kui brauseris on avatud kataloogileht: järgmise klõpsu teenindab teine eksemplar. Kontrollige eraldi, et pärast `docker compose restart nginx` ning `docker compose stop app1` + `docker compose restart nginx` käivitub süsteem uuesti (nginx käivitub isegi siis, kui üks eksemplar on välja lülitatud).

> Mida kaitse katab: **ühe rakenduse** kokkukukkumist/peatamist/taaskäivitamist. Kogu serveri, `db` või `nginx`-i teenuse riket see ei kata — andmebaasi jaoks on vaja replikatsiooni/HA-plaani ja varukoopiaid (jaotis 9).

## 8. HTTPS-sertifikaadid

### 8.1. Iseallkirjastatud (arendus, demo)

`./scripts/gen-selfsigned-cert.sh <domeen või IP> [päevade arv]` → loob `certs/fullchain.pem` ja `certs/privkey.pem`. Seejärel `docker compose up -d` (või `nginx -s reload`, kui nginx juba töötab). Skript ei kirjuta olemasolevat sertifikaati üle — kustutage failid `certs/*.pem` käsitsi.

### 8.2. Let's Encrypt (toodangudomeen)

Tingimused: `PS_DOMAIN` osutab teie serverile, port 80 on internetist ligipääsetav, nginx juba töötab (ta väljastab kontrollfaile kaustast `certbot-www/`).

```bash
# Väljastamine (asendage domeen ja e-post)
docker run --rm \
  -v "$PWD/certs-le:/etc/letsencrypt" \
  -v "$PWD/certbot-www:/var/www/certbot" \
  certbot/certbot certonly --webroot -w /var/www/certbot \
  -d shop.example.ee --email admin@example.ee --agree-tos --no-eff-email

# Paigaldamine nginx-i (cp -L viib sümbollingid tegelikeks failideks)
cp -L certs-le/live/shop.example.ee/fullchain.pem certs/fullchain.pem
cp -L certs-le/live/shop.example.ee/privkey.pem   certs/privkey.pem
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload

```

Uuendamine (sertifikaat kehtib 90 päeva; käivitada kord nädalas cron-i kaudu, uuendatakse ainult siis, kui kehtivust on < 30 päeva):

```bash
docker run --rm -v "$PWD/certs-le:/etc/letsencrypt" -v "$PWD/certbot-www:/var/www/certbot" certbot/certbot renew --webroot -w /var/www/certbot \
 && cp -L certs-le/live/shop.example.ee/fullchain.pem certs/fullchain.pem \
 && cp -L certs-le/live/shop.example.ee/privkey.pem certs/privkey.pem \
 && docker compose exec nginx nginx -s reload

```

Kui päris sertifikaat töötab, lülitage sisse HSTS: kommenteerige lahti rida `Strict-Transport-Security` failis `nginx/nginx.conf` ja käivitage `nginx -t` + `nginx -s reload`. Samuti eemaldage rida `add_header X-Upstream ...` (see on vajalik ainult demoks).

## 9. Varundamine ja taastamine (käsitsi)

Automaatset varundamist ja HA-plaani haldab Database Manager; allpool on käsitsi käsud, mis on alati käepärast. Varundada tuleb **mõlemad** mahud: andmebaas ja poe failid.

```bash
mkdir -p backups
STAMP=$(date +%F_%H%M)

# Andmebaas (järjepidev tõmmis poodi peatamata)
docker compose exec -T db sh -c 'exec mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" --single-transaction --routines --databases "$MARIADB_DATABASE"' \
  | gzip > "backups/db_$STAMP.sql.gz"

# Poe failid (tootepildid, moodulid, seadistus)
docker run --rm -v ee-bali_psdata:/data:ro -v "$PWD/backups:/backup" alpine \
  tar czf "/backup/psdata_$STAMP.tgz" -C /data .

ls -lh backups/

```

**Andmebaasi taastamine** (asendab praegused andmed!):

```bash
gunzip -c backups/db_<märgend>.sql.gz | docker compose exec -T db sh -c 'exec mariadb -uroot -p"$MARIADB_ROOT_PASSWORD"'
docker compose restart app1 app2

```

**Poe failide taastamine:**

```bash
docker compose stop app1 app2 nginx
docker run --rm -v ee-bali_psdata:/data -v "$PWD/backups:/backup" alpine \
  sh -c 'rm -rf /data/* /data/.[!.]* 2>/dev/null; tar xzf /backup/psdata_<märgend>.tgz -C /data'
docker compose up -d

```

**Kontrollige varukoopiat kindlasti vähemalt üks kord:** taastage see koopiale (teine kaust/projekt) ja veenduge, et pood avaneb ning kataloogis on tooted. Hoidke koopiaid väljaspool serverit.

## 10. Probleemide diagnostika

| Sümptom | Tõenäoline põhjus | Mida teha |
| --- | --- | --- |
| `docker compose up` kirjutab `required variable ... is missing` | `.env` on täitmata | täita `DB_PASSWD`, `DB_ROOT_PASSWD`, `ADMIN_PASSWD` |
| `nginx` taaskäivitub tsüklis, logides `cannot load certificate` | puuduvad failid kaustas `certs/` | `./scripts/gen-selfsigned-cert.sh <domeen>` või jaotis 8.2 |
| `Bind for 0.0.0.0:443 failed: port is already allocated` | port on hõivatud (Apache/Nginx hostis) | peatada kolmanda osapoole teenus: `sudo ss -ltnp | grep -E ':80|:443'` |
| Brauser: `502 Bad Gateway` | mõlemad eksemplarid pole kättesaadavad | `docker compose ps`; `docker compose logs --tail=50 app1 app2` |
| `app1` on pikalt olekus `starting` | käib paigaldamine; või andmebaas pole kättesaadav / parool on vale | `docker compose logs -f app1`; oodata kuni 10 minutit; kontrollida `docker compose ps db` |
| `app1` muutus olekusse `unhealthy` | paigaldamine lõppes veaga (pole võrku keelepaki jaoks, valed andmebaasi andmed) | vt `logs app1`; kui `PS_LANGUAGE` ≠ `en`, proovida `en`; seejärel `docker compose up -d app1` |
| `Access denied for user` pärast parooli muutmist failis `.env` | MariaDB rakendab paroole ainult mahu loomisel | taastada vana parool failis `.env` **või** muuta andmebaasis: `docker compose exec db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e "ALTER USER \"$MARIADB_USER\"@\"%\" IDENTIFIED BY \"UUS\";"'`, seejärel kirjutada sama parool faili `.env` ja käivitada `docker compose up -d` |
| Lõputud ümbersuunamised / leht ilma stiilideta / `http://`-lingid | PrestaShop ei näe HTTPS-i | kontrollida, et `apache/behind-proxy.conf` on külge haagitud (`docker compose exec app1 cat /etc/apache2/conf-enabled/behind-proxy.conf`) ja administraatorivaates on sisse lülitatud *Enable SSL* ja *on all pages* |
| Pood avaneb, kuid lingid viivad `localhost`-ile / võõrale domeenile | paigaldamisel märgiti teine `PS_DOMAIN` | *Shop Parameters → Traffic & SEO → SEO & URLs → Set shop URL* |
| `413 Request Entity Too Large` | fail on suurem kui 64 MB | suurendada `client_max_body_size` failis `nginx.conf`, `nginx -s reload` (ja `upload_max_filesize` PHP-s) |
| Kõik päringud lähevad ühele eksemplarile | teine pole `healthy` või langes kogumist välja (`max_fails`) | `docker compose ps`; `logs nginx | grep -i upstream` |
| `nginx: [emerg] unknown directive "http2"` / `invalid parameter "resolve"` | nginx-i tõmmis on vanem kui 1.27.3 | määrata failis `.env` `NGINX_IMAGE=nginx:1.28-alpine` või uuem |
| Miski ei aidanud | — | `docker compose logs --since 15m > /tmp/ee-bali.log` ja edastada logi arendajatele |

## 11. Täielik lähtestamine (ohtlik: kustutab andmed)

Kasutage ainult testkeskkonnas või pärast kontrollitud varukoopiat.

```bash
docker compose down -v          # konteinerid, võrgud ja MAHUD (andmebaas ja poe failid)
docker compose up -d            # puhas paigaldus otsast peale (PS_INSTALL_AUTO=1 failis .env)

```

## 12. Turvalisuse kontrollnimekiri

* [ ] `.env` ei ole Gitis (on failis `.gitignore`), õigused `600`, paroolid on unikaalsed ja pikad.
* [ ] Väljapoole on avatud ainult pordid 80 ja 443; andmebaasi porti ei avaldata (nii on seadistatud compose-failis).
* [ ] Toodangudomeen töötab Let's Encrypti sertifikaadiga, HSTS on sisse lülitatud, sertifikaadi kehtivusaega jälgitakse.
* [ ] Administraatori ja paigaldaja kaustad on ümber nimetatud (`PS_FOLDER_ADMIN`, `PS_FOLDER_INSTALL`); `PS_DEV_MODE=0`.
* [ ] Toodanguserveris on eemaldatud demorida `X-Upstream` failist `nginx.conf`.
* [ ] Tõmmised on fikseeritud märgenditega (mitte `latest`), uuendused paigaldatakse jaotise 5 järgi pärast varundamist.
* [ ] Andmebaasi ja `psdata` varukoopiaid tehakse regulaarselt, neid hoitakse väljaspool serverit ja taastamist on kontrollitud.
* [ ] Poe administraatori parool on esialgsest muudetud; võimaluse korral on sisse lülitatud kaheastmeline autentimine.

## Lisa. Hoidla failid

| Fail | Otstarve |
| --- | --- |
| `docker-compose.yml` | teenuste, võrkude ja mahtude kirjeldus |
| `.env.example` | seadete mall (kopeeritakse failiks `.env`) |
| `nginx/nginx.conf` | HTTPS, `app1`/`app2` koormuse jaotamine, tõrkesiire, logid |
| `apache/behind-proxy.conf` | annab PrestaShopile teada, et väljastpoolt kasutatakse HTTPS-i |
| `scripts/gen-selfsigned-cert.sh` | iseallkirjastatud sertifikaat demoks |
| `certs/` | `fullchain.pem`, `privkey.pem` (ei kommiita hoidlasse) |
| `certbot-www/` | Let's Encrypti domeenikontrolli kaust |
| `backups/` | käsitsi tehtud varukoopiad (ei kommiita hoidlasse) |

```

```
