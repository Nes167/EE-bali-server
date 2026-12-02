# EE-bali

- **Projekt:** EE-bali e-poe serveritaristu
- **Õppeaine / Asutus:** Rakendusserverid (Tallinna Tööstushariduskeskus)
- **Dokumendi tüüp:** Tehniline spetsifikatsioon (Faas 2)
- **Platvorm:** Docker Compose
- **Peamised tehnoloogiad:** Docker, Nginx, MariaDB, Prometheus, cAdvisor, Grafana
- **Meeskond:** Anastassia Mayba, Milana Kasimtseva, Mariia Novozhenina, Yelizaveta Ilnitskaya, Kirill Slõkov
- **Versioon / Kuupäev:** 1.0 (04.12.2026)

## 1. Projekti eesmärk
EE-bali projekti eesmärk on luua Docker Compose'i abil hallatav, turvaline ja tõrkekindel serveritaristu valmis kosmeetika e-poe veebirakendusele. Projekti põhifookus on süsteemiadministreerimisel, koormuse jagamisel, turvalisel HTTPS-ühendusel, andmebaasi varundamisel ning teenuste seirel.

Lahenduse peamised eesmärgid:
- Veebiliikluse suunamine ja koormuse jagamine Nginx pöördproksi abil.
- Turvalise HTTPS-ühenduse (TLS/SSL) seadistamine.
- Kahe paralleelse rakenduskonteineri (App1 ja App2) käitamine tõrkekindluse tagamiseks.
- Andmebaasi (MariaDB) püsiv andmetalletus ja regulaarne varundamine.
- Konteinerite ja süsteemi ressursikasutuse ning logide seire Grafana armatuurlaual.
- Süsteemi kiire taastamine teenuse või konteineri rikke korral.

## 2. Süsteemi arhitektuur
Kogu serveritaristu käivitatakse Docker Compose'i abil ühtses isoleeritud Dockeri sillavõrgus `ee_bali_net`. Allolev joonis kirjeldab teenuste vahelist liiklust, porte ja andmevooge.

![EE-bali Arhitektuur](architecture.png)

### 2.1. Võrk ja avalikud pordid
| Võrk / Port | Protokoll | Eesmärk |
| :--- | :--- | :--- |
| `ee_bali_net` | Docker Bridge | Konteinerite omavaheline sisevõrk |
| Port 80 | HTTP | Automaatne ümbersuunamine HTTPS-ile (301 redirect) |
| Port 443 | HTTPS (TLS) | E-poe avalik veebiliides läbi Nginx pöördproksi |
| Port 3000 | HTTP | Grafana seire- ja logihalduse armatuurlaud |

### 2.2. Konteinerid ja meeskonna vastutus
| Konteiner | Tehnoloogia / Roll | Pordid / Maht | Vastutaja |
| :--- | :--- | :--- | :--- |
| `ee_bali_nginx` | Nginx pöördproksi, HTTPS, Load Balancer | `80:80`, `443:443` | Kirill Slõkov |
| `ee_bali_app1` | E-poe rakenduse 1. eksemplar | sisemine `:80`, maht `app_data` | Mariia Novozhenina |
| `ee_bali_app2` | E-poe rakenduse 2. eksemplar | sisemine `:80`, maht `app_data` | Mariia Novozhenina |
| `ee_bali_db` | MariaDB relatsiooniline andmebaas | sisemine `:3306`, `db_data` | Yelizaveta Ilnitskaya |
| `ee_bali_cadvisor` | Konteinerite ressursimõõdikute koguja | sisemine `:8080` | Milana Kasimtseva |
| `ee_bali_prometheus` | Aegrea-andmebaas mõõdikute jaoks | sisemine `:9090` | Milana Kasimtseva |
| `ee_bali_grafana` | Seire armatuurlaud ja visualiseerimine | `3000:3000`, `grafana_data` | Milana Kasimtseva |

## 3. Kasutatavad tehnoloogiad ja automatiseerimine
- **Docker Compose:** Kõigi seitsme konteineri, võrgu ja püsivate andmemahtude keskne kirjeldamine ning käivitamine failist `docker-compose.yml`.
- **Nginx:** Päringute jaotamine upstream-plokis kahe rakenduse (`App1` ja `App2`) vahel ning SSL/TLS krüpteerimise haldamine.
- **MariaDB:** E-poe toote-, kasutaja- ja tellimusandmete püsiv salvestamine mahus `db_data`.
- **cAdvisor + Prometheus + Grafana:** Konteinerite CPU, mälu ja võrgukoormuse reaalajas jälgimine Grafana armatuurlaual.
- **GitHub ja Kanban:** Lähtekoodi, konfiguratsioonifailide versioonihaldus ja ülesannete jaotus Kanban-tahvlil (Anastassia Mayba).

## 4. Süsteemi turvalisus
- **Krüpteeritud ühendus:** Kõik HTTP-päringud (port 80) suunatakse automaatselt krüpteeritud HTTPS-ühendusele (port 443) TLS-sertifikaadi abil.
- **Saladuste haldus:** Andmebaasi ja Grafana paroolid hoitakse lokaalses `.env` failis, mida ei laadita GitHubi (repositooriumis on ainult mall `.env.example`).
- **Võrguisolatsioon:** Andmebaas ja rakenduskonteinerid ei ole otse internetti ega kohtvõrku avatud — ligipääs toimub ainult läbi Nginx pöördproksi.

## 5. Seire ja logihaldus
Seiresüsteem jälgib kõigi konteinerite tööolekut ja ressursikasutust. `cAdvisor` kogub Dockeri konteinerite mõõdikuid, `Prometheus` salvestab need ning `Grafana` kuvab visuaalsed graafikud (CPU, RAM, konteinerite staatus). Teenuste logisid jälgitakse tsentraalselt Docker Compose'i logikäsudega (`docker compose logs`).

## 6. Varundamine ja kõrge käideldavus (HA)
- **Kõrge käideldavus (HA):** Kasutusel on kaks identset rakenduskonteinerit (`App1` ja `App2`), mis jagavad ühist failimahtu (`app_data`) ja ühenduvad ühise andmebaasiga. Kõigile teenustele on määratud poliitika `restart: unless-stopped`.
- **Andmebaasi varundamine:** Andmebaasi varundamine toimub skriptiga `db/backup.sh` (tööriist `mariadb-dump`), mis salvestab ajatempliga SQL-varukoopia kataloogi `./db/backups/`.
- **Taastamine:** Andmekao või rikke korral taastatakse andmebaas viimasest kontrollitud varukoopiast ning konteinerid taaskäivitatakse.

## 7. Tõrkekindluse ja toimimise testimisplaan
| Nr | Teststsenaarium | Oodatav tulemus |
| :--- | :--- | :--- |
| 1 | HTTP -> HTTPS ümbersuunamine | Päring `http://ee-bali.local` suunatakse automaatselt `https://ee-bali.local` |
| 2 | Koormuse jagamine (Load Balancing) | Nginx jagab päringuid `App1` ja `App2` vahel, mõlemad kuvavad sama poodi |
| 3 | Tõrkekindluse test (`docker stop ee_bali_app1`) | E-pood jääb kasutajale kättesaadavaks läbi `App2`; Grafana näitab muutust |
| 4 | Varundamine ja taastamine | Skript `backup.sh` loob kehtiva SQL-faili ja andmed on sellest taastatavad |

## 8. GitHubi repositooriumi struktuur
```text
ee-bali-server/
├── README.md
├── TECH_SPEC.md
├── ADMIN_MANUAL.md
├── architecture.png
├── docker-compose.yml
├── .env.example
├── nginx/
│   └── nginx.conf
├── monitoring/
│   └── prometheus.yml
└── db/
    └── backup.sh
