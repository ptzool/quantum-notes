<p align="center">
  <img src="Resources/AppIcon-preview.png" alt="Quantum Notes ikon" width="180">
</p>

<h1 align="center">Quantum Notes</h1>

<p align="center">
  <a href="README.md">English</a> · <b>Magyar</b>
</p>

<p align="center">
  Titkosított jegyzetelő macOS-re (SwiftUI), post-quantum kriptográfiával.<br>
  Mappák, címkék, hivatkozások, előzmények, mellékletek, keresés, automatikus mentés és szinkron titkosított fájlmappán keresztül.
</p>

## Képernyőképek

<p align="center">
  <img src="docs/screenshots/en/02-notes-editor.png" alt="Ikonos, színes, szintezett mappák, jegyzetlista és Markdown szerkesztő" width="900">
</p>

| | |
|---|---|
| <img src="docs/screenshots/en/03-preview-inline-image.png" alt="Előnézet beágyazott képpel"> **Előnézet** beágyazott képekkel, hivatkozásokkal és mellékletekkel | <img src="docs/screenshots/en/04-history.png" alt="Előzmények panel változásnézettel"> **Előzmények**: minden módosítás soronként, a visszaállítás megerősítéssel |
| <img src="docs/screenshots/en/05-folders-and-photo.png" alt="Almappák ikonokkal és fotóval"> **Mappák** ikonnal, színnel, szinttel és jegyzetszámmal | <img src="docs/screenshots/en/06-trash.png" alt="Kuka"> **Kuka**: a törölt jegyzetek és mappák visszaállíthatók |
| <img src="docs/screenshots/en/07-settings-security.png" alt="Biztonsági beállítások"> **Biztonsági** beállítások: Argon2id, jelszó, helyreállítási kulcs, kulcscsere | <img src="docs/screenshots/en/08-settings-backup.png" alt="Mentés beállításai"> **Mentés**: időzített, aláírt, titkosított |
| <img src="docs/screenshots/en/01-setup.png" alt="Széf létrehozása"> **Első indítás**: új titkosított széf | <img src="docs/screenshots/en/10-locked.png" alt="Zárolt széf"> **Zárolt** állapot: jelszó vagy Touch ID |

A képek (angol felülettel) kitalált mintajegyzeteket mutatnak.

## Letöltés

A legfrissebb `QuantumNotes-<verzió>.dmg` a [Releases](https://github.com/ptzool/quantum-notes/releases) oldalon érhető el: nyisd meg, és húzd a **QuantumNotes** ikont az **Applications** mappába (macOS 26+, Apple silicon). A buildek még nincsenek notarizálva, ezért az első indítást a Rendszerbeállítások › Adatvédelem és biztonság › **Megnyitás mindenképp** gombbal kell jóváhagyni. Minden kiadáshoz tartozik `SHA256SUMS.txt` és GitHub build-tanúsítvány, lásd [Kiadások és verziózás](#kiadások-és-verziózás).

## Cél

Olyan jegyzetelő, amelynek az adatai akkor is védettek maradnak, ha a tárhelyszolgáltató, a szinkronszolgáltató vagy egy ellopott lemez a támadó kezében van, és amely a ma még nem létező kvantumszámítógépek ellen is felkészült.

- **Nulla bizalom a tárolóban:** minden fájl egyenként titkosított, a szinkronszolgáltató csak véletlen nevű, azonos méretű blokkokat lát. Visszacserélést, törlést és visszaléptetést is észlel.
- **Két tényezős feloldás:** jelszó **és** eszközönkénti 256 bites kliens kulcs kell hozzá, a lopott széf és a kitalált jelszó együtt sem elég.
- **Post-quantum:** ML-KEM-1024 az eszközpárosításhoz, ML-DSA-87 az aláírásokhoz, AES-256 a tartalomhoz.
- **Offline-first, saját adat:** nincs szerver, nincs fiók. A széf egy mappa, amit te szinkronizálsz, mentesz és forgatsz.
- **Kényelmes marad:** gyors keresés, Markdown szerkesztő, hivatkozások, előzmények, Touch ID.

## Ahol most tartunk

Az alkalmazás működő, napi használatra alkalmas első változat (0.x). Az alábbi lista a megvalósított részeket mutatja, a tesztek (166 db) a Core rétegre vonatkoznak.

### Jegyzetelés

- Markdown szerkesztő élő szintaxiskiemeléssel, formázó sávval, szerkesztés/előnézet móddal, szószámmal
- Mappák és **almappák** tetszőleges mélységben, összecsukással, húzással és menüvel áthelyezéssel
- Mappánként választható **ikon** (56 SF Symbol), **szín** (12) és **szint** (0–5, a magasabb szint előrébb kerül)
- Címkék, címke szerinti szűrés, címke törlése az összes jegyzetről
- **Teendők nézet:** az összes jegyzet nyitott `- [ ]` sora egy listában, kattintásra ugrás a sorra, pipálás a listából
- **Sablonok és napi jegyzet:** beépített és saját sablonok (a „Sablonok” mappa jegyzetei, `{{date}} {{time}} {{datetime}} {{weekday}} {{title}}`), napi jegyzet (⇧⌘D)
- **Kapcsolati gráf** a `[[hivatkozásokból]]` (⇧⌘G): mozgatás, nagyítás, a kijelölt jegyzet környéke
- **Átnevezésálló hivatkozások:** a hivatkozásválasztó `[[id:<12 hex>|Szöveg]]` alakot szúr be; átnevezéskor a szöveg frissül, a `[[Régi cím]]` hivatkozások követik a jegyzetet
- **Hivatkozások** `[[Jegyzet címe]]` és `[[Jegyzet címe|szöveg]]` alakban, kattintásra ugrás, hiányzó cél létrehozása, visszahivatkozások, vissza gomb
- **Előzmények**: oldalsó panel a módosításokkal (mikor, hány sor, soronkénti diff), megerősítéssel védett visszaállítás, új jegyzetként mentés
- **Kuka**: a törölt jegyzetek visszaállíthatók; kézzel vagy 7, 30, 90 nap után automatikusan ürül
- **Több melléklet** jegyzetenként, húzással is
- **Képek a szövegben**: beillesztve (⌘V), ráhúzva vagy beszúrva az előnézetben megjelennek, csak a memóriában visszafejtve
- Rendezés módosítás, létrehozás vagy cím szerint, valamint **kézi sorrend húzással**
- Gyors, ékezet- és kisbetű-érzéketlen teljes szöveges keresés (csak memóriában)

### Biztonság

- AES-256-GCM fájlonkénti kulccsal, padding, titkosított metaadatok, véletlen (UUID) fájlnevek
- Jelszó (**Argon2id**, 256 MiB) + kliens kulcs, Touch ID, helyreállítási kulcs, **Shamir-féle felosztás** k/n részre
- Növekvő késleltetés ismételt rossz jelszó után; figyelmeztetés kikapcsolt FileVault esetén
- A mentés csak akkor áll vissza, ha a jelszó és a kliens kulcs igazolja, hogy a saját széfedből származik
- **ML-KEM-1024** eszközpárosítás ujjlenyomat-egyeztetéssel
- **Rollback- és törlésvédelem**: aláírt manifest és eszközönkénti legutóbb látott állapot
- **Kulcsforgatás**: megszakítás-biztos fő kulcs csere, kliens kulcs csere
- Képernyőfelvétel elleni védelem, core dump és debugger tiltás release buildben, kulcspufferek nullázása, vágólap automatikus törlése
- Automatikus zárolás inaktivitásra, alvásra, képernyőzárra, felhasználóváltásra

### Mentés és eszközök

- **Aláírt (ML-DSA-87) mentés** egy fájlba, útvonal- és aláírás-ellenőrzéssel
- **Automatikus mentés** megadott mappába: időzítve, változás esetén, zároláskor, régi mentések törlésével
- **Joplin import** JEX archívumból vagy RAW export mappából: jegyzetfüzetek, címkék, teendők, mellékletek és hivatkozások
- `qn` parancssori eszköz listázáshoz, kereséshez, megtekintéshez és exportáláshoz
- Saját alkalmazásikon
- A felület és a `qn` üzenetei **magyarul, angolul és németül** (a rendszer nyelvét követi, vagy a Beállítások › Általános alatt választható)

## Roadmap

A részletes, számozott feladatlista a [`.kiro/specs/quantum-notes/tasks.md`](.kiro/specs/quantum-notes/tasks.md) fájlban van (magyarul).

| Szakasz | Tartalom | Állapot |
|---|---|---|
| **0.1 Alap** | Széf, titkosítás, SwiftUI alkalmazás, `qn`, backup, párosítás | kész |
| **0.2 Védelem** | Rollback-védelem, memória- és kijelzővédelem, kulcsforgatás, Shamir | kész |
| **0.3 Használhatóság** | Almappák, mappastílus, előzmények, hivatkozások, szerkesztő, rendezés, automatikus mentés, ikon | kész |
| **0.4 Keményítés** | Argon2id a PBKDF2 helyett (verziózott, jelszócserekor átállítás), helyi késleltetés rossz jelszó után, FileVault ellenőrzés, szigorú backup-eredetellenőrzés | kész |
| **0.5 Adatkezelés** | Szemétkosár visszaállítással (kész), összefésülés vagy ütközési másolat két eszköz egyidejű szerkesztésekor, import Obsidian mappából, melléklet előnézet memóriából | tervezett |
| **0.6 Hardver és terjesztés** | Fejlesztői aláírás, App Sandbox, hardened runtime, Secure Enclave (KEM kulcs, kliens kulcs lezárása), notarizálás | tervezett, Apple Developer tanúsítvány kell |
| **0.65 Nyílt forrás** | Lokalizáció (magyar, angol, német: kész), CI és kiadások DMG telepítővel, GPL-3.0 licenc (kész), közreműködési útmutató | folyamatban |
| **0.7 Minőség** | `AppState` szétválasztása tesztelhető rétegre, `qn` integrációs tesztek, Keychain/Touch ID tesztek aláírt buildben, fuzz tesztek a fájlformátum-olvasókra, nagyobb padding-blokkok | tervezett |
| **1.0** | Külső biztonsági audit, iOS alkalmazás a Core könyvtárra építve (Secure Enclave, ugyanaz a párosítási folyamat) | cél |

Amit nem tervezünk: saját szinkronszerver, felhőfiók, valódi kvantumkulcs-szétosztás (QKD, speciális hardvert igényel).

## Használat röviden

- **Mappák:** a `+` gomb az oldalsávban vagy az eszköztár mappa gombja új mappát hoz létre. Ha egy mappa ki van jelölve, almappát. A mappákat és jegyzeteket húzással vagy a helyi menüvel lehet áthelyezni, a chevron összecsukja az almappákat. A helyi menü „Ikon és szint…” pontja ikont, színt és szintet állít.
- **Rendezés:** az eszköztár fel-le nyilas menüjében szempont és irány választható. Kézi sorrendhez húzd egy jegyzetet egy másik helyére a listában, ekkor a lista átáll a „Kézi” rendezésre. Keresés közben a találati sorrend érvényes.
- **Hivatkozás:** `[[Jegyzet címe]]` vagy `[[Jegyzet címe|megjelenő szöveg]]`. A szerkesztőben és az előnézetben is kattintásra odaugrik, a narancssárga hivatkozás még nem létező jegyzetre mutat, kattintásra létrejön. A bal felső nyíl visszalép. A cím alapján keres, kis/nagybetű és ékezet nélkül. A `[[id:…|szöveg]]` hivatkozás azonosító alapján mutat a jegyzetre, átnevezés után is működik; törölt jegyzetre mutatva nem hoz létre újat.
- **Előzmények:** az eszköztár óra gombja oldalsó panelt nyit a jegyzet módosításaival. Az 5 percen belüli mentések egy verzióba olvadnak, legfeljebb 60 verzió marad. A visszaállítás megerősítést kér, és a felülírt állapot külön verzióként megmarad. A rögzítés a Beállítások › Általánosban kapcsolható ki.
- **Kuka:** a törlés (helyi menü, ⌫, vagy ráhúzás a Kukára) a mellékletekkel és előzményekkel együtt a kukába teszi a jegyzetet. Mappa törlésekor a mappa az almappáival és az összes jegyzetével együtt a kukába kerül, egy jegyzet visszaállításakor a mappái is visszaállnak. A kukában lévő jegyzet csak olvasható, a helyi menüből vagy a felső sávból visszaállítható vagy véglegesen törölhető. A „Kuka ürítése…” mindent töröl belőle. Az automatikus ürítés a Beállítások › Általános alatt állítható (7, 30, 90 nap vagy soha, alapból 30). A kuka-állapot a jegyzettel együtt szinkronizálódik, így a többi eszközön is látszik. A `qn` a kukában lévő jegyzeteket nem mutatja.
- **Címkék:** a címkére jobb gombbal „Címke törlése…” az összes jegyzetről leveszi.
- **Automatikus mentés:** Beállítások › Mentés. Megadott mappába időbélyeges `QuantumNotes-ÉÉÉÉHHNN-ÓÓPPMM.qnbackup` fájlokat készít (15 percenként, óránként, 6 óránként vagy naponta), csak ha volt változás. Zároláskor is ment, ha maradt mentetlen változás. A megadott darabszám fölötti régi automatikus mentéseket törli, más fájlhoz nem nyúl. Csak feloldott széfnél fut.
- **Képek:** képernyőképet vagy másolt képet ⌘V-vel, képfájlt ráhúzással vagy a fénykép gombbal lehet beilleszteni. A kép titkosított mellékletként tárolódik, a szövegbe `![név](attachment:<azonosító>)` kerül, amit az előnézet kirajzol. A képeket csak a memóriában dekódolja, titkosítatlanul nem írja lemezre. A `qn export` ezeket a hivatkozásokat az exportált fájlokra írja át.
- **Mellékletek:** egy jegyzethez tetszőleges számú fájl csatolható a Hozzáadás gombbal vagy a jegyzetre húzással.
- **Joplin import:** Joplinban Fájl › Exportálás › JEX (vagy RAW), majd Quantum Notesban Fájl › Importálás Joplinból… (vagy Beállítások › Biztonsági mentés). Minden egy új „Joplin import (dátum)” mappába kerül. A jegyzetfüzetek megtartják a beágyazást, a címkék és a teendő-jelölés címke lesz, a mellékletek titkosítva a széfbe kerülnek, a `[szöveg](:/id)` hivatkozásokból `[[Cím|szöveg]]` lesz, a melléklet-hivatkozásokból 📎 jel. A titkosított, kukába tett és ütköző elemeket kihagyja és megszámolja. Maga az export titkosítatlan, ezért utána érdemes törölni.
- **Kulcsok:** Beállítások › Biztonság: jelszócsere, helyreállítási kulcs megjelenítése és felosztása, fő kulcs és kliens kulcs cseréje, új eszközök jóváhagyása.

## Telepítés és futtatás

Követelmény: macOS 26+, Swift 6 toolchain (a Command Line Tools elég, Xcode nem kell).

```sh
./scripts/build-app.sh      # build/QuantumNotes.app
open build/QuantumNotes.app
swift test                  # Core tesztek
```

Fejlesztői tanúsítvánnyal aláírva (`SIGN_IDENTITY="Apple Development: ..." ./scripts/build-app.sh`) a Touch ID kulcsa Keychain hozzáférés-vezérléssel védett. Ad-hoc aláírással (alapértelmezés) a Touch ID csak az alkalmazásban futó biometrikus kapu.

Az alkalmazás ikonját a `swift scripts/make-icon.swift` állítja elő (`Resources/AppIcon.icns`), a build szkript ezt másolja a csomagba.

## Nyelvek

Az alkalmazás a macOS nyelvi sorrendjét követi, és angolra esik vissza. A Beállítások › Általános › Nyelv felülírja (újraindítás után érvényes). A `qn` a `QN_LANG`, majd a `LANG`/`LC_ALL` változót nézi, például `QN_LANG=de build/qn list`.

A fordítások a `Resources/Localization/{hu,en,de}.lproj/Localizable.strings` fájlokban vannak, a kulcs a magyar forrásszöveg. Új nyelvhez másold az `en.lproj` mappát, fordítsd le az értékeket, és vedd fel a kódot az `L10n.supportedLanguages` listába és a `scripts/build-app.sh` `CFBundleLocalizations` tömbjébe. A `swift test` ellenőrzi, hogy minden nyelvben ugyanazok a kulcsok és helyőrzők vannak, és hogy a kódban használt minden `L10n.tr` kulcs le van fordítva.

## Kiadások és verziózás

A verziók a [szemantikus verziózást](https://semver.org/lang/hu/) követik: `FŐ.MELLÉK.JAVÍTÁS`, előzetes kiadásnál `-beta.1` jellegű utótaggal. A verzió egyetlen forrása a `vX.Y.Z` git tag: a `scripts/build-app.sh` beírja az app `Info.plist` fájljába (a Beállítások › Általános és a Névjegy ablak mutatja) és a `qn --version` kimenetébe. A nem tagre épülő helyi buildek `-dev+<commit>` jelölést kapnak.

**CI** (`.github/workflows/ci.yml`): minden `main` ágra pusholt commitnál és pull requestnél fut GitHub által biztosított macOS 26 gépen: tesztek, app build és csomagolási próba.

**Kiadás** (`.github/workflows/release.yml`): verzió-tag pusholásakor fut.

```sh
scripts/release.sh 0.5.0          # ellenőrzi a tiszta main ágat, tesztel, buildel, létrehozza a taget
git push origin main v0.5.0       # elindítja a kiadási workflow-t
```

A workflow teszteli és buildeli a taget, majd GitHub release-t készít ezekkel a fájlokkal:

| Fájl | Tartalom |
|---|---|
| `QuantumNotes-X.Y.Z.dmg` | Telepítő: az appot az Applications mappába kell húzni |
| `qn-X.Y.Z-macos-arm64.zip` | Parancssori eszköz a fordításaival |
| `SHA256SUMS.txt` | A két fájl ellenőrzőösszege |

A kiadási jegyzet az előző tag óta írt Conventional Commit üzenetekből készül (`scripts/release-notes.sh`). Az utótagos verziók GitHub pre-release-ként jelennek meg. Minden fájl SLSA build-tanúsítványt kap, ami a `gh attestation verify QuantumNotes-X.Y.Z.dmg --repo ptzool/quantum-notes` paranccsal ellenőrizhető.

**Aláírás és notarizálás** opcionális, és akkor kapcsol be, ha ezek a titkok léteznek (környezet: `release`): `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD`, `MACOS_SIGN_IDENTITY` (Developer ID Application), notarizáláshoz `NOTARY_KEY_P8_BASE64`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` (App Store Connect API kulcs). Nélkülük a kiadás ad-hoc aláírású. A tanúsítvány ideiglenes kulcskarikába kerül, amit a job végén töröl. Ez az ág Developer ID hiányában még nincs kipróbálva (roadmap 0.6).

A workflow-k védelme: az action-ök commit SHA-ra rögzítettek (a Dependabot frissíti őket), az alapértelmezett token jogosultság nélküli, minden job csak azt kéri, ami kell, a checkout nem tartja meg a hitelesítő adatokat, és a kiadás csak pusholt tagre fut, pull requestre soha.

## Parancssori eszköz (`qn`)

A `build-app.sh` a `build/qn` fájlt is előállítja. Ugyanazzal a jelszóval és kliens kulccsal old fel, mint az app. A jelszót a terminálon kéri be, nem argumentumból vagy környezeti változóból. A kliens kulcsot a Kulcstárból olvassa, a `--recovery-key` kapcsolóval a helyreállítási kulcsot (vagy annak Shamir-részeit) kéri.

```sh
build/qn list
build/qn search "kifejezés" --tag proj
build/qn show <id-előtag>
build/qn attachment <id> 1 ./kimenet.pdf
build/qn --recovery-key export ./plain     # TITKOSÍTATLAN Markdown + mellékletek
build/qn --vault ~/iCloud/Vault tags
```

Az `export` és az `attachment` titkosítatlan fájlt ír a lemezre (`0600` jogokkal), az `export` megerősítést kér, és nem ír nem üres mappába.

## Felépítés

- `Sources/QuantumNotesCore`: titkosítás, széf, backup, keresés, előzmények, hivatkozások. UI-független, iOS-en is használható lesz.
- `Sources/QuantumNotes`: SwiftUI alkalmazás.
- `Sources/qn`: parancssori eszköz.
- `Tests/QuantumNotesCoreTests`: a Core tesztjei.
- `Resources`: az alkalmazás ikonja és a fordítások (`Resources/Localization/<nyelv>.lproj/Localizable.strings`).
- `scripts`: csomagoló és ikongeneráló szkript.

## Biztonsági modell

| Réteg | Megoldás |
|---|---|
| Tartalom | AES-256-GCM, fájlonként külön HKDF-kulcs, AAD = típus + azonosító (fájlcsere és hamisítás észlelhető) |
| Jegyzetek, mappák | Cím, törzs, címkék, előzmények, mappanév is titkosítva; a fájlnevek véletlen UUID-k; 512 bájtos padding |
| Feloldás | Jelszó (**Argon2id** t=3, 256 MiB, 4 szál; a 0.6 előtti széfek frissítésig PBKDF2-HMAC-SHA512) **és** 256 bites kliens kulcs együtt. A `vault.json` KDF-paraméterei verziózottak, és minden munka előtt határérték-ellenőrzésen mennek át. Az Argon2 kód a változatlan referencia-implementáció (`Sources/CArgon2`), az RFC 9106 tesztvektoraival ellenőrizve |
| Rossz jelszó | 3 szabad próbálkozás, utána 5 s, 15 s, 30 s … legfeljebb 15 perc várakozás, az appban, a `qn`-ben, visszaállításkor és a belső jelszó-ellenőrzéseknél. Helyi lassítás; az offline próbálgatást az Argon2id és a kliens kulcs korlátozza |
| Kliens kulcs | Eszközönként a Keychainben (csak ezen az eszközön), plusz helyreállítási kulcs (Base32) |
| Touch ID | A master key biometrikus Keychain elemben, vagy (ad-hoc build) Touch ID kapu mögött |
| Új eszköz párosítása | **ML-KEM-1024**: az új eszköz publikus kulcsot tesz a széf `devices/` mappájába, egy feloldott eszköz a kliens kulcsot a KEM megosztott titkával lezárva adja át. Ujjlenyomat-egyeztetés védi a cserét |
| Backup | A titkosított fájlok egy archívumban, **ML-DSA-87** aláírással. Visszaállításhoz kell a jelszó és a kliens kulcs: ezeknek meg kell nyitniuk a mentés saját `vault.json` fájlját, és az aláírónak a széf fő kulcsából származtatott kulcsnak kell lennie. Az újraaláírt, idegen vagy módosított mentést a rendszer még a fájlok kiírása előtt elutasítja. Az automatikus mentés ugyanezt az archívumot írja a megadott mappába |
| Rollback- és törlésvédelem | Aláírt (ML-DSA-87), lezárt `manifest.qm`: fájlonkénti verzió és SHA-256, a `vault.json` hash-e. Minden eszköz a legutóbb látott manifest sorszámot a széf mappán kívül tárolja, így a régi manifest, a visszacserélt vagy törölt fájl figyelmeztetést ad |
| Memória és kijelző | Az ablakok ki vannak zárva a képernyőfelvételből (`sharingType = .none`), alapból bekapcsolva, a Beállítások › Általános alatt kapcsolható. Release buildben nincs core dump és tiltott a debugger csatolás (`PT_DENY_ATTACH`). A jelszóból és kulcsból készült köztes pufferek használat után nullázódnak. A vágólapra másolt titok „concealed” jelölést kap, 60 mp után, zároláskor és kilépéskor törlődik (ha közben nem írták felül) |
| Kulcsforgatás | A fő kulcs cseréje megszakítás-biztos: a fájlok `.new` előkészítő másolatként titkosulnak újra, a `vault.json` cseréje a commit pont, utána a másolatok a helükre kerülnek (megszakadt művelet a következő megnyitáskor befejeződik). A kliens kulcs cseréje érvényteleníti a párosított eszközök jóváhagyását. A helyreállítási kulcs Shamir-módszerrel (GF(256)) k/n részre osztható |
| Keresés | Csak memóriában, feloldáskor épül, zároláskor törlődik |
| Zárolás | Inaktivitás, alvó mód, képernyőzár, felhasználóváltás |
| FileVault | Indításkor ellenőrizve (`fdesetup isactive`); kikapcsolt állapotnál sáv figyelmeztet, mert a swap, az alvási kép és az ideiglenes fájlok visszafejtett szöveget tartalmazhatnak |

Az AES-256 szimmetrikus kulcsmérete kvantumszámítógéppel szemben is elegendő. A post-quantum primitívek (ML-KEM, ML-DSA) a kulcsátadást és az aláírást védik a „most gyűjtsd, később fejtsd" támadás ellen. Az igazi kvantumkulcs-szétosztás (QKD) speciális hardvert igényel, ezt az alkalmazás nem használja.

## Szinkron

A széf mappa fájljai egyenként titkosítottak és UUID-nevűek, ezért iCloud Drive-val, Syncthinggel vagy bármilyen fájlszinkronnal másolhatók. Az alkalmazás 5 másodpercenként beolvassa a külső változásokat. Az iOS alkalmazás ugyanezt a Core könyvtárat használhatja.

## Ismert korlátok

- A CryptoKit `SymmetricKey` tárolóját nem lehet kézzel nullázni, ezért a feloldott kulcsok a zároláskor a felszabadítással, nem azonnali felülírással tűnnek el. A Swift `String` jelszó sem nullázható. A `SecureBytes` (mlock) elérhető, de a kulcsok nem használják.
- A `sharingType = .none` a macOS 15+ ScreenCaptureKit alapú felvételeknél nem minden esetben érvényesül.
- Kulcsforgatás közben nem szabad a széfet más eszközön megnyitni. Fő kulcs cseréje után a többi eszközön a Touch ID elem érvénytelen, egyszer jelszóval kell feloldani, és az ottani rollback-állapot újraindul.
- A fájlméret, a módosítási idő és a jegyzetek száma látszik a szinkronszolgáltatónak.
- Két eszköz egyidejű írása versenyez az egyetlen manifesten, ez téves figyelmeztetést adhat. Az „Elfogadom az aktuális állapotot” művelet újraaláírja a manifestet.
- Feloldás közben a fájlokat csak módosítási idő változásakor hash-eli újra; a teljes ellenőrzés feloldáskor fut.
- Egyidejű szerkesztésnél ugyanazt a jegyzetet két eszközön a későbbi mentés felülírja (nincs összefésülés), és a felülírt változat nem kerül az előzményekbe.
- A hivatkozások cím alapján oldódnak fel, a jegyzet átnevezése megszakítja őket.
- Egy jegyzet előzményei legfeljebb 60 verziót és kb. 1 MB szöveget tartanak meg, a régebbiek kiesnek.
- Az automatikus mentés nem fut zárolt vagy nem futó alkalmazásnál, és a háttérben fut a széf használata közben, ezért ritkán a mentésben a manifest és egy fájl eltérhet. Visszaállítás után ez integritási figyelmeztetést adhat.
- A 0.6 előtti széfek PBKDF2-n maradnak, amíg a jelszót meg nem változtatod, vagy a Beállítások › Biztonság › „Frissítés Argon2id-re” gombot nem használod. A régebbi appverziók a frissített széfet nem tudják megnyitni (2-es fejlécverzió).
- A rossz jelszó számlálója a felhasználó állapotmappájában van, ezért ő maga nullázhatja; az offline támadást nem lassítja.
- A kijelölt mellékletek „Mentés másként" művelettel titkosítatlanul kerülnek lemezre.
- Elveszett jelszó vagy elveszett kliens kulcs és helyreállítási kulcs esetén az adat nem állítható vissza.
- Az AI blokkok a jegyzet szövegét titkosítatlanul küldik az Ollamának, ami a saját naplóiban vagy gyorsítótárában megőrizheti. Az alkalmazás nem hajt végre semmit abból, amit a modell visszaad.
- Az alkalmazás nem sandboxolt; a biometrikus Keychain védelemhez fejlesztői aláírás kell.

## Közreműködés és biztonsági bejelentés

- Hibák és ötletek: GitHub issue. A kódstílusról és a tesztekről a pull request leírásában kérünk rövid összefoglalót, a Core változásaihoz teszttel.
- Biztonsági hibát **ne** nyilvános issue-ban jelents, hanem a [SECURITY.md](SECURITY.md) szerint.
- Licenc: [GNU General Public License v3.0](LICENSE). A hozzájárulásokat ugyanezen licenc alatt fogadjuk el.
