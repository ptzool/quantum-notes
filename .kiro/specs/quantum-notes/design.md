# Terv: Quantum Notes

A követelményeket lásd a `requirements.md` fájlban. Ez a dokumentum a meglévő megvalósítást írja le.

## 1. Áttekintés

Három Swift Package target, függőség nélkül (csak Apple keretrendszerek):

```
QuantumNotesCore   Titkosítás, széf, backup, keresés, Keychain. UI-független, iOS-re is használható.
QuantumNotes       SwiftUI macOS alkalmazás (AppState + nézetek).
qn                 Parancssori eszköz a Core-ra építve.
```

Az app `scripts/build-app.sh` szkripttel épül `.app` csomaggá (Xcode nélkül is), alapértelmezetten ad-hoc aláírással.

## 2. Architektúra

```
┌──────────────┐   ┌──────────────┐
│ SwiftUI app  │   │ qn (CLI)     │
│ AppState     │   │              │
└──────┬───────┘   └──────┬───────┘
       └────────┬─────────┘
        ┌───────▼────────┐
        │ QuantumNotesCore│
        │ Vault           │  jegyzetek, mappák, mellékletek, szinkron a lemezről
        │ BackupArchive   │  aláírt egyfájlos mentés
        │ DeviceEnrollment│  ML-KEM-1024 eszközpárosítás
        │ SearchIndex     │  memóriabeli index
        │ SecretStore     │  Keychain (kliens kulcs, Touch ID kulcs, KEM seed)
        │ Crypto/*        │  KeySchedule, Sealed, RecoveryKey
        └────────────────┘
```

- `AppState` (`@MainActor ObservableObject`) az egyetlen állapottároló az UI-nak. A `Vault` nem szálbiztos, ezért csak innen használjuk; a lassú műveletek (KDF, backup) `Task.detached`-ben futnak.
- A szerkesztések az `AppState.notes` szótárba íródnak azonnal, a lemezre 600 ms-os debounce után. A keresési index ugyanitt frissül.

## 3. Kulcshierarchia

```
jelszó ──Argon2id (t=3, 256 MiB, p=4, salt; régi széf: PBKDF2-HMAC-SHA512 600k)──► 64 bájt ─┐
                                                     ├─ ikm = stretched ‖ CK
kliens kulcs (CK, 256 bit, Keychain) ────────────────┘
        │
        ▼ HKDF-SHA256 (salt = kdf.salt, info "qn/v1/password-kek")
   password KEK ──AES-GCM──► passwordSlot = seal(MK)         [vault.json]

MK (256 bit, véletlen)
  ├─ HKDF(salt = UUID bájtjai, info "qn/v1/note")        → jegyzet fájlkulcs
  ├─ HKDF(salt = UUID bájtjai, info "qn/v1/folder")      → mappa fájlkulcs
  ├─ HKDF(salt = UUID bájtjai, info "qn/v1/attachment")  → melléklet fájlkulcs
  ├─ HKDF(salt = vaultID,      info "qn/v1/header")      → keyCheck kulcs
  └─ HKDF(info "qn/v1/backup-signing") → 32 bájt seed → ML-DSA-87 kulcspár
```

- A jelszó önmagában nem elég a feltöréshez, mert a CK nem kerül a szinkronmappába.
- Fájlonkénti kulcs miatt a véletlen 96 bites nonce-ok soha nem halmozódnak egy kulcson.
- A Touch ID a master keyt közvetlenül oldja fel (`Vault.unlock(at:masterKey:)`), a `keyCheck` igazolja, hogy a kulcs helyes.

## 4. Lemezformátum

### 4.1 Könyvtárszerkezet

```
Vault/
├── vault.json              fejléc (egyetlen titkosítatlan fájl, nem tartalmaz jegyzetadatot)
├── notes/<UUID>.qn
├── folders/<UUID>.qf
├── attachments/<UUID>.qa
└── devices/<UUID>.json     eszközpárosítási rekord (publikus kulcs + opcionális grant)
```

### 4.2 `vault.json`

```
version: 1, vaultID, createdAt,
kdf: { algorithm: "argon2id-v19" | "pbkdf2-hmac-sha512", iterations, salt, memoryKiB?, parallelism? },
passwordSlot: Sealed(MK),    AAD "qn/v1/header/<vaultID>/slot"
keyCheck: Sealed("quantum-notes-vault-ok"), AAD "qn/v1/header/<vaultID>/check"
```

### 4.3 Titkosított fájl (`Sealed`)

```
"QN1" ‖ nonce(12) ‖ ciphertext ‖ tag(16)      AES-256-GCM
AAD = "qn/v1/<kind>/<UUID>/<label>"
```

Jegyzet és mappa esetén a nyílt szöveg: `uint32 BE hossz ‖ JSON ‖ nullák` 512 bájt többszörösére kitöltve. A melléklet kitöltetlen.

### 4.4 Jegyzet JSON

`id, title, body, folderID?, tags[], attachments[{id,fileName,size}], createdAt, modifiedAt`

### 4.5 Backup (`.qnbackup`)

```
"QNBK1\n" ‖ u64 createdAt ‖ u32 count ‖ count × (u32 pathLen, path, u64 dataLen, data)
‖ u32 sigLen ‖ ML-DSA-87 aláírás ‖ u32 pubLen ‖ publikus kulcs
```

Az aláírás az `sigLen` előtti összes bájtra vonatkozik. Visszaállításkor: aláírás ellenőrzése, útvonalak validálása (`vault.json` vagy `{notes,folders,attachments,devices}/<fájl>`), majd írás.

## 5. Fő folyamatok

### 5.1 Széf létrehozása

1. Jelszó ellenőrzés (`PasswordPolicy`).
2. MK, CK és KDF-só generálása; `passwordSlot` és `keyCheck` készítése.
3. Könyvtárak `0700`, fájlok `0600` jogokkal.
4. CK mentése a Keychainbe; a helyreállítási kulcs egyszeri megjelenítése.

### 5.2 Feloldás

Jelszó + CK → KEK → `passwordSlot` kinyitása → `keyCheck` ellenőrzés → fájlok beolvasása (`syncFromDisk`). A hibás fájlok a `unreadableFiles` listába kerülnek, a többi betöltődik. Hiba esetén egységes `invalidCredentials`.

### 5.3 Szinkron

`Vault.syncFromDisk()` fájlonként a módosítási idő alapján dönt az újraolvasásról. A hiányzó fájl törlést jelent. Az `AppState` 5 másodpercenként hívja, és összefésüli a függő (még nem mentett) szerkesztésekkel úgy, hogy azok nyernek.

Ütközés: utolsó író nyer (nincs összefésülés).

### 5.4 Eszközpárosítás

```
Új eszköz                                  Feloldott eszköz
 ML-KEM-1024 kulcspár (seed → Keychain)
 devices/<id>.json {publicKey}  ──sync──►  Függő kérés + ujjlenyomat
                                            ujjlenyomat egyeztetése (kézzel)
                                            (ss, ct) = pub.encapsulate()
                                            wrap = HKDF(ss, salt = vaultID‖deviceID,
                                                        info "qn/v1/device-grant")
                                            grant = {ct, Sealed(CK, wrap)}
 grant olvasása ◄────────────────sync────  devices/<id>.json
 ss = priv.decapsulate(ct) → CK kinyerése
 CK → Keychain, rekord törlése, jelszóval feloldás
```

Az ujjlenyomat a publikus kulcs SHA-256 hash-ének első 10 bájtja (`A1B2-C3D4-E5F6-0718-293A`). Ez védi a cserét attól, aki ír a szinkronmappába.

### 5.5 Zárolás

`flushPendingSaves` → háttérfeladatok és eseményfigyelő leállítása → `vault`, jegyzetek, mappák és index eldobása → `locked` fázis.

## 6. UI

- Fázisok: `setup` (létrehozás / visszaállítás), `locked`, `needsClientKey` (helyreállítási kulcs vagy eszközkérés), `unlocked`.
- `unlocked`: háromoszlopos `NavigationSplitView` (oldalsáv: mappák, címkék; jegyzetlista; szerkesztő).
- Beállítások: Általános (auto-zárolás, széf helye), Biztonság (Touch ID, jelszócsere, helyreállítási kulcs, eszközjóváhagyás), Mentés.
- Megoldás a CLT-s buildre: az SDK `@State` makrójának bővítménye csak Xcode-ban van, ezért a `Compat.swift` `LocalState` aliasa a property wrapper-t használja.

## 7. Fenyegetési modell

| Támadó | Képesség | Védelem | Maradék kockázat |
|---|---|---|---|
| Szinkronszolgáltató, lemezlopás | Olvassa a széf mappát | AES-256-GCM, jelszó + CK kell | Fájlméret, darabszám, időbélyeg látszik |
| Szinkronszolgáltató, aktív | Fájlt módosít, cserél | GCM hitelesítés, AAD kötés | **Visszacsere régi változatra és törlés nem észlelt** |
| Jelszó-találgatás offline | Fejléc másolat | CK nélkül nem sikerülhet; Argon2id 256 MiB | Régi széf PBKDF2-n marad frissítésig |
| Kvantumgép, „most gyűjtsd, később fejtsd" | Rögzíti a forgalmat és fájlokat | AES-256, ML-KEM-1024 a kulcsátadásra | – |
| Ugyanazon felhasználó más programja | Keychain-elem kérése | Eszközhöz kötött elem | Ad-hoc buildben a Touch ID csak kapu, a CK nem biometrikus |
| Fizikai hozzáférés feloldott gépen | Memória, képernyő | Auto-zárolás | Kulcsok nincsenek kinullázva, nincs képernyőfelvétel-védelem |
| Hamis eszközkérés | Rekordot ír a `devices/` mappába | Kézi ujjlenyomat-egyeztetés | Felhasználói hiba |
| Hamis backup | Ismeretlen mentés | ML-DSA ellenőrzés, útvonal-validálás | Eredetet csak feloldás után veti össze, és csak figyelmeztet |

## 8. Tesztelés

Swift Testing, `Tests/QuantumNotesCoreTests/VaultTests.swift`, 20 teszt:

- létrehozás és feloldás oda-vissza, rossz jelszó és rossz CK, jelszócsere, Touch ID-s master key feloldás;
- lemezen nincs nyílt szöveg (törzs, cím, címke, mappanév, melléklet és fájlnevek);
- módosított és kicserélt jegyzetfájl elutasítása;
- melléklet kör, útvonal eltávolítás, törlés; mappatörlés és hurokvédelem;
- külső változás és törlés felvétele;
- backup kör, módosított és csonkolt mentés elutasítása;
- eszközpárosítás kör, hibás eszköz és hibás széf elutasítása, teljes folyamat a széf mappán át;
- helyreállítási kulcs kódolás és ellenőrzőösszeg, jelszószabály, keresés, címke-normalizálás, ujjlenyomat.

Nincs automatikus teszt: az `AppState`, a SwiftUI nézetek, a Keychain/Touch ID réteg és a `qn` (ezeket kézzel próbáltuk, a `qn`-t pty-n keresztül).

## 9. Ismert korlátok és tervezett fejlesztések

Lásd `tasks.md`.
