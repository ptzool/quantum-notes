# Követelmények: Quantum Notes

Titkosított jegyzetelő alkalmazás macOS-re (Joplin / Obsidian jellegű), post-quantum kriptográfiával. A későbbiekben iOS kliens is készül ugyanarra a Core könyvtárra.

## Szójegyzék

- **Széf (vault):** a titkosított jegyzetek, mappák és mellékletek könyvtára.
- **Master key (MK):** véletlen 256 bites kulcs, ebből származik minden fájlkulcs.
- **Kliens kulcs (CK):** véletlen 256 bites, eszközhöz kötött kulcs. A jelszóval együtt kell a feloldáshoz.
- **Helyreállítási kulcs:** a CK Base32 kódolású, ellenőrzőösszeges, ember által leírható formája.
- **Szinkronmappa:** a széf könyvtára, amelyet külső fájlszinkron (iCloud Drive, Syncthing) másol az eszközök között.

## 1. Jegyzetek, mappák, címkék

**Felhasználói történet:** jegyzeteket szeretnék írni, mappákba rendezni és címkékkel ellátni.

1.1 A rendszer lehetővé teszi jegyzet létrehozását, szerkesztését és törlését (cím, Markdown törzs).
1.2 A rendszer lehetővé teszi beágyazott mappák létrehozását, átnevezését és törlését.
1.3 Mappa törlésekor az alárendelt mappák és jegyzetek a törölt mappa szülőjébe kerülnek.
1.4 A rendszer elutasítja azt a mappamozgatást, amely hurkot hozna létre a mappafában.
1.5 A rendszer jegyzetenként tetszőleges számú címkét támogat; a címke kisbetűs, `#` nélküli, szóköz helyett kötőjellel.
1.6 A rendszer Markdown előnézetet ad (címsor, felsorolás, idézet, kódblokk, inline formázás).
1.7 A szerkesztés automatikusan mentődik, legfeljebb 1 másodperc késéssel; zároláskor és kilépéskor minden függő módosítás mentődik.

## 2. Mellékletek

**Felhasználói történet:** fájlokat szeretnék csatolni a jegyzetekhez.

2.1 A rendszer tetszőleges fájlt csatolhat jegyzethez, legfeljebb 256 MB méretig.
2.2 A melléklet külön titkosított fájlként tárolódik; a jegyzet csak hivatkozást tartalmaz.
2.3 A jegyzet törlésekor a mellékletei is törlődnek.
2.4 A melléklet fájlnevéből a rendszer eltávolítja az útvonalat (csak a fájlnév marad).
2.5 A melléklet kimentése előtt a rendszer jelzi, hogy a kimenet titkosítatlan lesz.

## 3. Keresés

**Felhasználói történet:** gyorsan meg akarom találni a jegyzeteimet.

3.1 A rendszer teljes szöveges keresést ad a címben, törzsben, címkékben és mellékletnevekben.
3.2 A keresés kis- és nagybetű, valamint ékezet érzéketlen; több kifejezés esetén mindegyiknek egyeznie kell.
3.3 A címben egyező találatok előrébb kerülnek, utána a legutóbb módosított jegyzetek.
3.4 A találatok szűkíthetők címkével és mappával (almappákat is beleértve).
3.5 A keresési index kizárólag memóriában létezik, feloldáskor épül, zároláskor törlődik; lemezre nem kerül.

## 4. Titkosítás és hitelesítés

**Felhasználói történet:** biztos akarok lenni benne, hogy a jegyzeteimet kvantumszámítógéppel és a szinkronszolgáltatóval szemben is csak én olvashatom.

4.1 A rendszer minden jegyzetet, mappát és mellékletet AES-256-GCM-mel titkosít, fájlonként külön, a master keyből HKDF-fel származtatott kulccsal.
4.2 A rendszer a titkosításhoz kötött kiegészítő adatként (AAD) megadja az objektum típusát és azonosítóját, így a fájlcsere és a típuscsere észlelhető.
4.3 A rendszer a jegyzet címét, törzsét, címkéit, mappanevét és a melléklet nevét is titkosítja; a fájlnevek véletlen UUID-k.
4.4 A rendszer a jegyzet- és mappafájlok tartalmát 512 bájt többszörösére tölti ki a pontos méret elrejtéséhez.
4.5 A rendszer a módosított, csonkolt vagy kicserélt fájlt elutasítja, és a hibás fájlt nem olvasható fájlként jelzi, a többi adat olvasható marad.
4.6 A rendszer a post-quantum primitíveket használja: ML-KEM-1024 az eszközpárosításhoz, ML-DSA-87 a backup aláírásához.
4.7 A rendszer nem használ külső (harmadik fél) kriptográfiai függőséget; csak az Apple CryptoKit és CommonCrypto API-kat.

## 5. Feloldás és kliens kulcs

**Felhasználói történet:** csak az én kliens kulcsommal és jelszavammal lehessen feloldani a jegyzeteket.

5.1 A rendszer a master keyt kizárólag a jelszóból és a kliens kulcsból együtt származtatott kulccsal lezárva tárolja a fejlécben.
5.2 A jelszóból kulcsot Argon2id (RFC 9106, alapértelmezés t=3, 256 MiB, p=4) származtat, majd HKDF-fel keveredik a kliens kulccsal. A régi, PBKDF2-HMAC-SHA512 (legalább 200 000 iteráció) széfek nyithatók maradnak, és jelszócserekor vagy kérésre Argon2id-re állnak át. A KDF a fejlécben verziózott (fejlécverzió 1: PBKDF2, 2: Argon2id), a paraméterek határait a rendszer a számítás előtt ellenőrzi.
5.2a Ismételt rossz jelszó után (3 szabad próbálkozás felett) a rendszer növekvő várakozást ír elő, legfeljebb 15 percet.
5.2b Indításkor a rendszer ellenőrzi a FileVault állapotát, és kikapcsolt állapotnál figyelmeztet.
5.3 A rendszer legalább 12 karakteres jelszót követel meg, legalább két karakterosztállyal.
5.4 A rendszer a kliens kulcsot eszközönként a Keychainben tárolja, csak ezen az eszközön elérhetően, iCloud Keychain szinkron nélkül.
5.5 Széf létrehozásakor a rendszer egyszer megjeleníti a helyreállítási kulcsot, és csak megerősítés után engedi bezárni az ablakot.
5.6 A rendszer rossz jelszó és rossz kliens kulcs esetén ugyanazt a hibát adja, így nem árul el információt arról, melyik hibás.
5.7 A rendszer lehetővé teszi a jelszó módosítását a jelenlegi jelszó megadásával; az adatok újratitkosítása nélkül.
5.8 A rendszer a helyreállítási kulcs megjelenítését jelszó újbóli megadásához köti.
5.9 A rendszer a helyreállítási kulcs beírásakor ellenőrzőösszeggel jelzi az elírást.

## 6. Touch ID

**Felhasználói történet:** Touch ID-val is fel akarom oldani a széfet.

6.1 A felhasználó a Beállításokban be- és kikapcsolhatja a Touch ID-s feloldást.
6.2 Bekapcsoláskor a rendszer a master keyt biometrikus védelemmel tárolja a Keychainben.
6.3 Ha a build fejlesztői aláírás nélkül készült és a Keychain biometrikus hozzáférés-vezérlése nem elérhető, a rendszer a master keyt eszközhöz kötött Keychain-elemben tárolja, és kiolvasás előtt Touch ID megerősítést kér. A dokumentáció jelzi, hogy ez gyengébb védelem.
6.4 A Touch ID megszakítása nem jelenít meg hibát; a jelszavas feloldás elérhető marad.

## 7. Automatikus zárolás

7.1 A rendszer a széfet konfigurálható inaktivitási idő (1–30 perc, alapértelmezés 5) után zárolja.
7.2 A rendszer a széfet azonnal zárolja alvó módba lépéskor, képernyő elalvásakor, képernyőzároláskor és felhasználóváltáskor.
7.3 Zároláskor a rendszer eldobja a kulcsokat, a jegyzeteket és a keresési indexet a memóriából, és előbb elmenti a függő módosításokat.

## 8. Szinkron

**Felhasználói történet:** több eszközön akarom használni, és később iOS-en is.

8.1 A széf mappa helye szabadon választható, így iCloud Drive vagy Syncthing mappába tehető.
8.2 A szinkronmappában kizárólag titkosított adat és a fejléc van; a kliens kulcs soha nem kerül oda.
8.3 A rendszer 5 másodpercenként beolvassa a lemezen megváltozott, hozzáadott és törölt fájlokat, és frissíti a nézetet.
8.4 A külső frissítés nem írhatja felül a még el nem mentett szerkesztést.
8.5 A Core könyvtár nem függ az UI-tól, így iOS alkalmazásban is használható.

## 9. Új eszköz párosítása

**Felhasználói történet:** új eszközt szeretnék hozzáadni anélkül, hogy a kliens kulcsot be kellene gépelnem.

9.1 Az új eszköz ML-KEM-1024 kulcspárt készít, a privát részt a saját Keychainjében tartja, a publikus részt a széf `devices/` mappájába teszi.
9.2 Feloldott eszközön a felhasználó jóváhagyhatja a kérést; a rendszer a kliens kulcsot a KEM megosztott titkából származtatott kulccsal lezárva adja át.
9.3 Mindkét eszköz megjeleníti a publikus kulcs ujjlenyomatát, és a jóváhagyás előtt a felhasználónak össze kell vetnie.
9.4 Az új eszköz az átvett kliens kulccsal és a jelszóval old fel, majd törli a párosítási rekordot.
9.5 A rendszer nem adja át a kliens kulcsot más eszköz privát kulcsával vagy más széf azonosítóval megnyitható módon.
9.6 Alternatívaként a felhasználó a helyreállítási kulcs beírásával is beállíthatja a kliens kulcsot.

## 10. Backup és visszaállítás

**Felhasználói történet:** biztonsági mentést szeretnék, amelyet bárhol tárolhatok.

10.1 A rendszer egyetlen `.qnbackup` fájlba menti a széf összes (már titkosított) fájlját.
10.2 A mentés ML-DSA-87 aláírást tartalmaz, amelynek kulcsa a master keyből származik.
10.3 A mentés megnyitásához ugyanaz a jelszó és kliens kulcs kell, mint a széfhez.
10.4 Visszaállításkor a rendszer ellenőrzi az aláírást, és hibás vagy csonka mentést elutasít anélkül, hogy fájlt írna.
10.5 Visszaállításkor a rendszer csak ismert útvonalakat fogad el (abszolút útvonal, `..` és ismeretlen mappa elutasítva).
10.6 Visszaállításkor a rendszer a jelszóval és a kliens kulccsal megnyitja a mentés fejlécét, a fő kulcsból származtatja az aláíró kulcsot, és ha ez eltér a mentés aláírójától, a visszaállítást fájlírás előtt elutasítja.
10.7 A rendszer nem ír felül meglévő széfet visszaállításkor.

## 11. Parancssori eszköz

**Felhasználói történet:** parancssorból is el akarom érni a jegyzeteimet, vészhelyzetben is.

11.1 A `qn` eszköz listáz, keres, megjelenít jegyzetet, listáz címkét és mappát, kimenti a mellékletet.
11.2 A `qn export` Markdown fájlokba és mellékletmappákba írja ki a teljes széfet.
11.3 A jelszót és a helyreállítási kulcsot a terminálról, visszhang nélkül kéri; nem fogad el titkot argumentumból vagy környezeti változóból.
11.4 A kimeneti fájlokat `0600` jogokkal írja, nem ír felül meglévő fájlt, és nem ír nem üres célmappába.
11.5 Az `export` explicit megerősítést (`igen` vagy `--yes`) kér, mert titkosítatlan adatot ír.

## 12. Nem funkcionális követelmények

12.1 **Platform:** macOS 26 vagy újabb; natív SwiftUI felület.
12.2 **Jogosultságok:** a széf fájljai `0600`, a könyvtárak `0700` jogokkal jönnek létre.
12.3 **Írás:** a fájlok atomikusan íródnak, hogy megszakadt írás ne hagyjon félkész fájlt.
12.4 **Naplózás:** a rendszer nem naplóz jegyzettartalmat, jelszót vagy kulcsot.
12.5 **Hálózat:** az alkalmazás nem létesít hálózati kapcsolatot; a szinkron a külső fájlszinkron feladata.
12.6 **Tesztelhetőség:** a Core logika UI nélkül tesztelhető; a titkosítási, hamisítás-észlelési, backup- és párosítási viselkedést automatikus tesztek fedik.
12.7 **Nyelv:** a felhasználói felület magyar.

## 13. Hatókörön kívül (jelenleg)

- Valódi kvantumkulcs-szétosztás (QKD); speciális hardvert igényel.
- Egyidejű szerkesztés összefésülése (last-writer-wins marad).
- Többfelhasználós megosztás.
- iOS alkalmazás (a Core arra készül, de még nincs).
- Böngészős vagy webes hozzáférés.
