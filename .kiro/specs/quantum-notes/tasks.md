# Feladatok: Quantum Notes

`[x]` kész, `[ ]` tervezett. A követelmény-hivatkozások a `requirements.md` számozására mutatnak.

## Megvalósítva

- [x] 1. Projektváz: Swift Package (Core, app, CLI, tesztek), `build-app.sh` csomagoló szkript
- [x] 2. Titkosítási alapok (4.1–4.5)
  - [x] 2.1 `Sealed`: AES-256-GCM, AAD, padding
  - [x] 2.2 `KeySchedule`: HKDF fájlkulcsok, PBKDF2 + CK KEK
  - [x] 2.3 `RecoveryKey`: Base32 + ellenőrzőösszeg (5.9)
- [x] 3. Széf (1, 2, 5, 8)
  - [x] 3.1 Létrehozás, feloldás, jelszócsere, `keyCheck`
  - [x] 3.2 Jegyzetek, mappák (hurokvédelem, újraszülőzés törléskor)
  - [x] 3.3 Mellékletek
  - [x] 3.4 `syncFromDisk` külső változásokra
- [x] 4. Keresési index (3)
- [x] 5. Eszközpárosítás ML-KEM-1024-gyel (9)
- [x] 6. Backup ML-DSA-87 aláírással, útvonal-ellenőrzéssel (10)
- [x] 7. Keychain réteg és Touch ID (6): biometrikus hozzáférés-vezérlés, ad-hoc build esetén kapus tartalék
- [x] 8. SwiftUI alkalmazás (1, 5–8, 10)
  - [x] 8.1 Létrehozás, zárolt nézet, hiányzó kliens kulcs, helyreállítási kulcs ablak
  - [x] 8.2 Oldalsáv, jegyzetlista, szerkesztő, Markdown előnézet, címkék, mellékletek
  - [x] 8.3 Beállítások: auto-zárolás, Touch ID, jelszócsere, eszközjóváhagyás, backup
  - [x] 8.4 Automatikus zárolás (inaktivitás, alvó mód, képernyőzár)
- [x] 9. Parancssori eszköz `qn` (11)
- [x] 10. Core tesztcsomag és README (jelenleg 166 teszt)

## Tervezett: biztonság

- [x] 11. Rollback- és törlésvédelem (fenyegetési modell: aktív szinkronszolgáltató)
  - [x] 11.1 Aláírt manifest (`manifest.qm`): fájlok listája, jegyzetenkénti verziószám, tárolt hash; ML-DSA-87 aláírás a master keyből származtatott kulccsal
  - [x] 11.2 Eszközönként tárolt legutóbb látott manifestverzió; visszalépés és hiányzó fájl esetén figyelmeztetés
  - [x] 11.3 A `vault.json` fejléc hitelesítése a manifestben
  - [x] 11.4 Tesztek: visszacserélt jegyzet, törölt fájl, régi manifest
- [x] 12. Memória- és kijelzővédelem
  - [x] 12.1 Ablak `sharingType = .none` (képernyőfelvétel és megosztás ellen)
  - [x] 12.2 `PT_DENY_ATTACH` és core dump tiltás release buildben
  - [x] 12.3 Kulcsok kézi kinullázása zároláskor, érzékeny pufferek `mlock`-kal
  - [x] 12.4 Vágólap: bármely másolt titok automatikus törlése (a helyreállítási kulcsnál már megvan)
- [x] 13. Master key forgatás és a helyreállítási kulcs védelme
  - [x] 13.1 Új MK generálása és az összes fájl újratitkosítása, megszakítás-biztos módon
  - [x] 13.2 CK forgatás, eszközök újrapárosítása
  - [x] 13.3 Shamir-féle titokmegosztás a helyreállítási kulcshoz (pl. 2/3)
- [ ] 14. Kulcstár és hardver
  - [ ] 14.1 Fejlesztői aláírás támogatása és dokumentálása (`SIGN_IDENTITY`), App Sandbox és hardened runtime entitlementek
  - [ ] 14.2 Az eszköz KEM kulcsa `SecureEnclave.MLKEM1024`-be
  - [ ] 14.3 A CK lezárása Secure Enclave-es kulccsal
  - [ ] 14.4 Notarizálás
- [x] 15. Jelszóból kulcs: Argon2id (PBKDF2 helyett, `kdf.algorithm` és fejlécverzió, régi széfek átállítása jelszócserekor vagy kérésre; vendorolt referencia-implementáció, RFC 9106 tesztvektor)
- [ ] 16. Kisebb keményítések
  - [x] 16.1 Backup eredet-ellenőrzés elutasítással, fájlírás előtt, jelszóval és kliens kulccsal (10.6)
  - [x] 16.2 Helyi késleltetés ismételt rossz jelszó után
  - [x] 16.3 FileVault ellenőrzés indításkor, figyelmeztetés
  - [ ] 16.4 Nagyobb padding-blokkok vagy csomagolt tárolás a metaadatszivárgás csökkentésére
  - [ ] 16.5 A backup- és fájlformátum-olvasók fuzz tesztelése
- [ ] 17. Külső biztonsági audit a v1.0 előtt

## Tervezett: funkciók

- [x] Almappák (egymásba ágyazható mappák, összecsukás, húzással és menüvel áthelyezés)
- [x] Több melléklet jegyzetenként (húzással is), átdolgozott szerkesztő élő Markdown kiemeléssel és teljes szélességű elrendezéssel
- [x] Mappa ikon, szín és szint
- [x] Címke törlése az összes jegyzetről
- [x] Jegyzetek rendezése (módosítás, létrehozás, cím) és kézi sorrend húzással
- [x] Előzmény-visszaállítás megerősítéssel, a felülírt állapot megőrzésével és „új jegyzetként” móddal
- [x] Automatikus mentés megadott mappába (időzítés, megőrzési szám, zároláskori mentés)
- [x] Alkalmazásikon (`scripts/make-icon.swift`)
- [x] CI/CD: GitHub Actions (tesztek minden pushra és PR-ra), kiadás verzió-tagre DMG telepítővel, `qn` zip-pel, ellenőrzőösszegekkel és build-tanúsítvánnyal; szemantikus verziózás git tagekből
- [x] Lokalizáció: magyar, angol, német (`Resources/Localization`, `L10n`, nyelvválasztó, `qn` is), teljességét teszt ellenőrzi
- [x] 18a. Képek a jegyzet szövegében (beillesztés, húzás, beszúrás; előnézet memóriából, `qn export` átírja a hivatkozást)
- [ ] 18b. Egyéb mellékletek (PDF) előnézete memóriából
- [x] 19. Jegyzetek közti hivatkozások (`[[cím]]`, `[[cím|szöveg]]`), visszahivatkozások, kattintásra ugrás, hiányzó cél létrehozása
- [x] 19b. Teendők összesítő nézete (`NoteTasks`), sablonok és napi jegyzet (`TemplateEngine`, `Folder.role`), kapcsolati gráf (`LinkGraph`, `GraphLayout`), jegyzet-azonosítós hivatkozások átnevezés-követéssel
- [ ] 20. Összefésülés ütközéskor (verziótörténet vagy ütközési másolat)
- [x] 21a. Jegyzetek verziótörténete (oldalsó panel, diff, visszaállítás)
- [x] 21b. Szemétkosár visszaállítással, végleges törléssel, ürítéssel és automatikus lejárattal; mappa törlésekor a teljes almappa-szerkezet és a jegyzetek a kukába kerülnek, visszaállításkor a mappák is visszajönnek
- [x] 22a. Importálás Joplinból (JEX és RAW): jegyzetfüzetek, címkék, teendők, mellékletek, hivatkozások
- [ ] 22b. Importálás Obsidian mappából
- [ ] 23. iOS alkalmazás a Core könyvtárra építve (Secure Enclave, `SecureEnclave.MLKEM1024`, ugyanaz a párosítási folyamat)

## Tesztlefedettség pótlása

- [ ] 24. Az `AppState` logika szétválasztása tesztelhető rétegre és tesztek (szerkesztés-debounce, szinkron-összefésülés, zárolás)
- [ ] 25. `qn` integrációs tesztek (jelszó-prompt pty-n át)
- [ ] 26. Keychain és Touch ID réteg tesztelése aláírt buildben
