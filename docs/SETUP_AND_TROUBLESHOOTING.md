# Relocation — complete setup aur troubleshooting guide

Updated: **18 October 2026**. Yeh guide isi repository ke current implementation ke liye hai. Android/OEM/VM version badalne par menus aur compatibility change ho sakti hai.

## 1. Sab se pehle: kya kaam karta hai?

Relocation ek hi app hai: **Map, Virtual Camera, Cam, Settings**. Alag VCAM app install/enable karna zaroori nahi. Package **com.relocation.app** hai. Minimum Android **8.0 / API 26** hai.

| Feature | Current implementation | Device evidence |
|---|---|---|
| Existing mock location | Map selection, existing service, ON/OFF | Existing implementation preserved; full live GPS regression har naye device par karein |
| Internal image/video source | Selected media Relocation ke apne preview/Cam mein | Android 9 guest mein image preview aur Cam JPEG save verify hua |
| Internal video playback/photo from frame | Loop, rotation, mirroring, current playhead capture | Code/tests available; complete video device matrix pending |
| Embedded Camera1 module | Scoped preview, NV21 callbacks, simulated JPEG | Android 9 guest helper mein preview aur EXIF-marked JPEG callback verify hua |
| Other Camera1 apps | Framework + scope + app allowlist required | Har target ka preview **aur saved photo** separately verify karna hai |
| Camera2 / compatible CameraX paths | Opt-in experimental Android 9 session/preview + JPEG/YUV planes | Default OFF; [exact setup/limits](CAMERA2_COMPATIBILITY.md). Har target ka actual preview/capture/save test required |
| Native virtual camera creation | Ordinary APK ke liye unavailable in current build | Capability detection/fallback implemented; registration implemented nahi |
| Virtual video recording/MP4 export | Not implemented | Video source select karna recording replacement ke barabar nahi |
| LSPatch | Injection backend not implemented | Is build ke liye setup/download karne ki zaroorat nahi |

**Important:** Preview dikhna, JPEG callback aana aur Gallery mein file save hona teen alag checks hain. Module “available” ya “ready” hone ka matlab har app “active” nahi.

## 2. Host aur guest ka farq

Physical phone = **host**. Virtual Master ke andar Android = **guest**.

1. Host par installed Relocation aur guest mein imported Relocation alag installations hain.
2. Dono ki permissions, selected media, target lists aur settings alag hoti hain.
3. Guest framework sirf usi guest ke processes par apply hota hai.
4. Target app bhi usi guest mein honi chahiye. Guest Relocation host WhatsApp/Camera ko replace nahi karti.
5. Guest Android 9 ko host Android 13/14 ki APIs nahi miltin.
6. Guest Gallery ka output host Gallery mein automatically aana guaranteed nahi. VM ke normal export/share feature se bahar nikalein.

**Working arrangement:** physical phone → Virtual Master guest → Relocation + compatible framework + authorized Camera1 target.

## 3. Apna setup choose karein

### A. Normal non-root phone

Map/mock location aur Relocation ka internal virtual Cam use karein. Magisk/LSPosed required nahi. Is mode mein kisi doosri ordinary camera app ko selected media dena current implementation support nahi karti.

### B. Non-root host ke andar compatible rooted guest

Host ko root kiye baghair guest ke supported framework path ko test kar sakte hain. Guest runtime, root support aur camera forwarding VM vendor par depend karte hain. Sirf Relocation import karna enough nahi.

### C. Pehle se rooted physical test device

Compatible Magisk/Zygisk/LSPosed setup par embedded module test kar sakte hain. Yeh guide physical phone unlock/flash/root karne ka generic recipe nahi hai. Device-specific firmware aur recovery planning zaroori hai.

### Data wipe ke bare mein

Relocation update ya switch ON/OFF khud factory reset nahi karta. Lekin physical bootloader unlock Android ke documented flow mein data reset karta hai. “Zero wipe root guaranteed” assume na karein. Pehle se unlocked device par bhi firmware-specific risk alag hai. Is project ke VM setup mein host bootloader unlock/flash/root nahi kiya gaya. [Android bootloader documentation](https://source.android.com/docs/core/architecture/bootloader/locking_unlocking), [official Magisk installation guide](https://topjohnwu.github.io/Magisk/install.html).

## 4. APK install/update — doosre device par

1. Current debug APK lein: **build/app/outputs/apk/debug/app-debug.apk**.
2. File trusted local transfer se target phone par copy karein.
3. Android file manager mein APK kholein. Agar Android pooche to sirf us installer/file manager ko “Install unknown apps” allow karein.
4. Existing installation ke upar **Update** karein. App uninstall ya Clear storage na karein.
5. Signing certificate same hona chahiye. Doosre computer ki debug key automatically same nahi hoti.
6. Install ke baad Relocation kholein aur onboarding complete karein.
7. Guest ke liye neeche wala VM import flow use karein; host update guest ko update nahi karta.

**Signing mismatch:** INSTALL_FAILED_UPDATE_INCOMPATIBLE ya “App not installed” aaye to pehle package/signing key check karein. Data bachana hai to same original signing key se build lein. Uninstall ko first solution na banayein. Current Gradle release configuration bhi debug signing use karti hai; production distribution se pehle planned release signing setup chahiye.

## 5. Onboarding accordion — har permission ke steps

Current app setup gate required checks complete hone tak main tabs nahi kholta. Har card expand karke instructions dekhein; Android setting change karne ke baad app mein wapas aayein taake actual state recheck ho.

| Card | Kya karna hai | Kyun chahiye |
|---|---|---|
| Storage, Android 8–9 | Enable → Allow; permanently denied ho to App info → Permissions | Legacy Gallery export; Android 10+ par yeh separate gate nahi |
| Location | Enable → precise location / while using app | Existing location reading/mock workflow |
| Camera | Enable → Allow | Existing physical GPS-stamp Cam aur Camera1 testing |
| Notifications | Android 13+ par Allow | Existing location-service notification/alerts; older versions ka behavior different |
| Developer Options | About phone → Build number seven taps → System → Developer Options ON | Android mock-location provider setup |
| Mock location app | Developer Options → Select mock location app → Relocation | Android ko authorized mock provider batana |
| Battery optimization | Battery settings → All apps → Relocation → Don’t optimize / Allow | Existing service ko unnecessary restriction se bachana |

OEM par “Unrestricted”, “Background activity”, “Autostart” jaise extra options mil sakte hain. Android battery-optimization exemption aur OEM ka battery mode alag controls ho sakte hain: app ka gate specifically exemption check karta hai. Phone/guest dono par jo installation use kar rahe hain usi ki settings change karein.

Developer Options **camera interception permission nahi** hain. Mock location select karne se Xposed/native camera access nahi milta.

## 6. Existing Map/mock-location setup

1. Main tabs mein Map kholein.
2. Location search ya coordinates/map selection se desired point select karein.
3. Existing mock-location control se ON karein.
4. Authorized location test consumer mein result dekhein.
5. OFF karke confirm karein ke injection stop hui.

Coordinate pill selected point dikhata hai. Map tiles/address blank hon to network/provider issue aur selected coordinates ko alag check karein. Blank tiles ka matlab saved coordinates delete hona nahi.

### Developer Options OFF par optional reset

Settings → Location → **Reset when Developer Options turn off** default **OFF** hai.

1. OFF rakhne par app saved coordinate ko is policy se auto-reset nahi karti; Android independently mock permission revoke kar sakta hai.
2. ON karein to observed ON→OFF transition injection stop karke real-location reset pending karta hai.
3. Device location ON rakhein aur real GPS fix ka wait karein. Missing/mock-marked fix accept nahi hota.
4. Real fix na mile to zero coordinates fabricate nahi hote; reset pending rehta hai aur injection stopped rehti hai.
5. Pending reset cancel karna ho to toggle OFF karein.
6. App/service process absent ho to continuous observation possible nahi. Next launch par persisted last state se recheck hota hai; process absence ke andar poora OFF→ON cycle reconstruct nahi hota.

## 7. Internal Virtual Camera — bina root ke

1. Virtual Camera tab kholein.
2. **Select Image** ya **Select Video** tap karein.
3. Photo Picker/Files mein locally available supported file choose karein. Android 9 guest mein Files picker aa sakta hai.
4. Import/validation complete hone dein. Image JPG/JPEG/PNG/WebP device decoder ke mutabiq; video MP4/common Android-supported codecs hon.
5. Virtual Camera switch ON karein.
6. **Automatic detection** default reh sakta hai. Sirf internal test ke liye **Internal Simulation** explicitly select kar sakte hain.
7. Cam tab kholein: selected source dikhni chahiye. Camera2/CameraX hook ke baghair bhi Relocation ka apna Cam selected media use karta hai.
8. Capture tap karein. Save success/path dekhein; failure par Retry save aaye to usay use karein.
9. Cam output **Pictures/LocationStamp** mein jata hai. Existing GPS stamp controls apply rehte hain.
10. Virtual Camera tab ka **Capture simulated photo** selected media ka JPEG **Pictures/Relocation** mein export karta hai; saved capture share action available hota hai.
11. Switch OFF karein: synthetic preview/decoding stop hoti hai; Cam physical camera path par wapas jata hai.

Selected source app-private copy mein rakha jata hai aur restart par restore hota hai. Original gallery file edit nahi hoti. Successful replacement selection purani private copy replace karta hai; failed import previous selection retain karta hai. Current import limit **512 MB** hai.

### Video/transform controls

Loop Video, Mirror source aur Rotation correction use kar sakte hain. Internal preview muted hai. Still photo video ke capture-event playhead se banti hai. Background/tab hide/OFF par unnecessary video decoding stop hoti hai. External hook ke liye mirror front-lens-specific hai; internal preview ka mirror selected source par apply hota hai. Current external feed bounded ten frames/second hai; high-FPS/video-recording replacement expect na karein.

## 8. Virtual Master / Android 9 — step by step

Yeh exact observation **Virtual Master 3.2.85**, Android 9/API 28 guest, arm64, ROM 1059 par hai. Har VM build mein same Magisk option guaranteed nahi. Guest recovery/backup ka vendor-supported tareeqa pehle samajh lein; existing guest reset/recreate karna required step nahi.

### Step 1: Relocation aur target guest mein install karein

1. APK host Downloads mein copy karein.
2. VM ke floating menu → **Import** kholein.
3. Folder button → **Import Files** → Import → host Downloads mein Relocation APK select karein.
4. Ads aayein to normal close/Continue to app ka wait karein; unrelated advertisement buttons setup ka part nahi.
5. **Import Records** mein Relocation ke saamne **Imported successfully** dekhein. “Copying file 100%” installation complete hone ka proof nahi.
6. Guest launcher se Relocation kholein. Latest visible UI/status se version update verify karein; version name akela enough nahi, current builds same version name rakh sakte hain.
7. Guest ke andar onboarding permissions complete karein.
8. Authorized Camera1 target bhi guest ke andar install/import karein.
9. Media guest Files/Gallery mein accessible ho, phir guest Relocation mein choose karein.

### Step 2: Guest Magisk runtime available hai ya nahi?

Tested VM mein official Magisk APK ko normal Import Files se import karne par Virtual Master ne special guest-restart prompt diya. VM ne apna bundled **Magisk 25200 (6066b5cf)** runtime diya aur VM Settings mein **Magisk Enabled** option appear hua. Imported official APK ka version aur VM runtime version same nahi thay.

1. Sirf VM ke documented guest integration ka use karein. Generic physical-phone boot image patch/flash commands guest setup ka part nahi.
2. Guest Magisk Home par Installed/runtime state dekhein. Sirf manager icon installed hona root/runtime activation ka proof nahi.
3. Guest Magisk → Settings → **Zygisk ON** karein.
4. Virtual Master ke outer **VM Settings → Restart VM** se clean restart karein.
5. Guest Magisk Home par **Zygisk: Yes** confirm karein.
6. Special guest integration option hi na mile to random root APKs/legacy installers try na karein; vendor compatibility verify karein ya internal simulator use karein.

Tested session mein guest Magisk ka direct Reboot “Restarting”/core-process warning par atka tha. Outer Restart VM se guest recover hua. **Restart VM**, **Reset**, **Repair**, **Restore**, **Delete VM** ek cheez nahi hain; data-preserving troubleshooting mein in destructive options ko replaceable samajh kar select na karein.

### Step 3: LSPosed runtime guest mein install karein

Official LSPosed instructions Magisk module installation, Zygisk flavor ke liye Zygisk enablement, aur runtime reboot require karti hain. [Official LSPosed setup](https://github.com/LSPosed/LSPosed/wiki/How-to-use-it).

Tested guest combination ka archive: **LSPosed-v1.9.2-7024-zygisk-release.zip**, original project's [1.9.2 release](https://github.com/LSPosed/LSPosed/releases/tag/v1.9.2). Yeh tested artifact hai, har naye Android ke liye latest/recommended compatible version ka claim nahi. Original repository ka stated support Android 8.1–14 hai; newer Android par is old release ki compatibility assume na karein. [Project support statement](https://github.com/LSPosed/LSPosed/blob/master/README.md).

1. Official archive lein, filename/version/architecture verify karein.
2. Host se archive normal Import Files se guest mein import karein.
3. Guest Magisk → Modules → **Install from storage** kholein.
4. Guest internal storage label, tested guest mein **Pixel 4**, → **Imports → Files** kholein.
5. Correct Zygisk ZIP choose karein; APK ko module ZIP ki jagah select na karein.
6. Installer ke end tak wait karein. **Done** verify karein. Initial Zygisk activation se pehle tested attempt fail hua tha.
7. Outer VM Settings → Restart VM karein.
8. LSPosed status/manager mein framework activation check karein. ZIP installation success akeli activation proof nahi.
9. Manager launcher absent ho to same official archive ka **manager.apk** normal guest import se install kiya ja sakta hai. Manager APK runtime module ka substitute nahi.
10. Already-working LSPosed ke saath unused legacy Xposed Installer/Riru variants mix na karein.

### Step 4: Relocation module aur scope

1. Guest LSPosed → Modules → **Relocation** kholein.
2. **Enable module ON** karein.
3. Relocation ka own process/helper available rakhein. Manager module package ko implicit scope mein rakh sakta hai; entry hidden ho to relevant Hide filter inspect karein.
4. Sirf authorized camera target select karein. Tested guest Camera package **com.android.camera2** tha. Package name mein “camera2” hone se actual API automatically prove nahi hoti.
5. System apps hidden hon to menu → Hide → System apps filter inspect karein.
6. System Framework, Android System, System UI, Magisk aur unrelated apps ko scope mein select karna camera replacement ka requirement nahi.
7. Separate VCAM module enable na karein; Relocation ka embedded module use ho raha hai.
8. Target ke Android App info → **Force stop** → OK karein, phir relaunch karein. Storage clear/uninstall na karein. Framework module update/scope change purane running process mein automatically inject hona guaranteed nahi.

### Step 5: Relocation ki target allowlist

1. Guest Relocation → Virtual Camera → valid media select → switch ON.
2. Method **Automatic detection** ya **Relocation module · Camera1** choose karein.
3. **Target Applications** kholein.
4. Installed apps mein desired package check karein; search label ya package se karein.
5. App catalog unavailable ho to **Add package manually** use karein; exact guest package name chahiye.
6. Framework scope **aur** Relocation target allowlist, dono mein same target hona chahiye.
7. Doosri guest/host installation ki settings is list ko configure nahi kartin.

### Step 6: Pehle module helper test

1. **Test Relocation Camera1 module** tap karein.
2. “NOT loaded in this process” aaye to camera replacement test aage successful assume na karein; activation/scope/process restart fix karein.
3. Preview selected image/video se match karein.
4. Capture test JPEG callback mein simulated EXIF marker validate karta hai.
5. Success text **Simulated JPEG received through Camera1 hook; capture-event metadata present** module path ki evidence hai.
6. **Helper test auto-save Gallery screen nahi hai.** Iska capture returned JPEG/metadata test karta hai; Gallery save ke liye Cam tab ya Virtual Camera export use karein.
7. Close test karein, phir external target open karein.

### Step 7: External app ka end-to-end test

1. Target camera kholein aur preview selected source se compare karein. Distinct source se comparison asaan hota hai.
2. Target ka photo Capture press karein.
3. Target Gallery/thumbnail mein **new saved output** kholein. Sirf shutter animation enough nahi.
4. App close/reopen karke output ka persist hona check karein.
5. Capture fail ho to helper result, target phase, target storage permission/free space aur callback compatibility alag investigate karein.
6. Relocation mein target status refresh karein; stale report ko current Active na samjhein.
7. OFF test zaroor karein: Relocation switch OFF → target camera close/reopen → physical feed restore verify karein.

## 9. Rooted physical device ka setup

Already-working, authorized test-device root/framework ho to:

1. Android version/ABI aur framework compatibility verify karein.
2. Magisk/Zygisk/LSPosed runtime properly active ho; sirf manager packages install hona enough nahi.
3. Same Relocation APK install/update karein.
4. Device onboarding complete karein.
5. LSPosed mein Relocation enable aur authorized target scope set karein.
6. Relocation target allowlist configure karein.
7. Affected app processes force-stop/relaunch karein; runtime installation/update ke liye framework-documented reboot follow karein.
8. Helper → preview → JPEG → external saved-file → OFF restoration sequence run karein.

KernelSU-compatible runtime combinations is session mein test nahi hue. Manager detect hone se support assert nahi hota. Physical root banking/DRM/work-profile/OTA behavior ko affect kar sakta hai; signing/integrity/liveness checks bypass karna is app ka supported use/setup nahi.

## 10. Native VirtualDeviceManager ka version aur limitation

**VirtualDeviceManager public class Android 14 / API 34 se hai.** Android 9/API 28 aur tested Android 13/API 33 par yeh newer class available nahi. Iska hona ordinary APK ko physical-camera override nahi deta. Official public reference mein hardware support query **isVirtualCameraSupported** version **37.2** par add hui hai; query true hona session creation/activation ka proof nahi. [Android API reference](https://developer.android.com/reference/android/companion/virtual/VirtualDeviceManager).

App-streaming virtual-device creation documented privileged role/permission environment se linked hai. Normal Camera permission, Developer Options, mock-provider selection ya ADB install is authorization ko create nahi karte. Current Relocation build creation unavailable report karke internal fallback use karta hai. Native virtual-device context aur Virtual Master Android guest alag concepts hain. [AOSP app-streaming permissions](https://source.android.com/docs/core/permissions/app-streaming).

## 11. Status messages ko kaise samjhein

| Message/badge | Matlab | Next step |
|---|---|---|
| Automatic detection | Selected method, active-feed claim nahi | Neeche actual readiness/target status dekhein |
| Virtual Camera Disabled | Toggle OFF | Desired source ke saath ON karein |
| Ready — internal simulation | Relocation app-local feed ready | Cam/export use karein; external override expect na karein |
| Ready — waiting for scoped Camera1 target | Module detected, external feed unconfirmed | Scope + allowlist + fresh target process check karein |
| Module test active in Relocation — no external feed confirmed | Own helper feed active | External target separately test karein |
| Active — Relocation Camera1 module | Recent external target frame/capture report | Actual preview aur saved file still visually verify karein |
| Module NOT loaded / not active | Own process mein framework module unavailable | Guest/runtime/module enablement/restart check karein |
| Camera replacement unavailable / no recent handshake | Current target activity confirm nahi | Last result, process/scope/allowlist aur refresh check karein |
| Camera2 path unsupported | Compatibility switch OFF, API28 ke ilawa Android version, ya unsupported output/session | Android 9 guest mein experimental mode aur Camera2 test use karein; private/protected/recording paths supported nahi |
| Selected Media Invalid | Missing/corrupt/failed decode | Valid source reselect karein |
| Camera Replacement Failed | Processing error retained | Source, permissions, decoder, resource state investigate karein |

Recent feed heartbeat roughly **5 seconds** mein expire hoti hai. Target close hone ke baad Active expire hona expected hai. Last unsupported/error/closed result current active-feed claim se separate hai. Root status “Not requested / not verified” intentionally conservative hai; su file/manager icon se verified root claim nahi hota.

## 12. Common issues aur solutions

### 12.1 App onboarding par hi rehti hai

Har accordion card ka actual state dekhein. Guest vs host settings match karein. Permanently denied permission App info se allow karein. Battery exemption specifically verify karein. Developer Options mein **Relocation** selected ho, koi aur location app nahi. Settings se wapas aane par refresh ka wait karein. Unsupported OEM setting ko solve karne ke liye random privileged grants na dein.

### 12.2 API 28 has no public VirtualDeviceManager

Yeh expected API limitation hai. Reinstall/data clear se Android 9 mein newer API nahi aayegi. Internal Cam chalega; external Camera1 ke liye working guest module path chahiye.

### 12.3 Image Relocation mein hai, doosri app real camera dikhati hai

Pehle same Android instance confirm karein. Phir framework runtime → Relocation enablement → scope → app allowlist → fresh target process → actual Camera1 API check karein. Android 9 par experimental Camera2 switch se standard preview/JPEG/YUV paths test ho sakte hain; CameraX private-buffer/recording paths aur universal app compatibility supported nahi. Internal fallback doosri app mein automatically route nahi hota.

### 12.4 Preview virtual hai, Capture/save nahi hota

Preview rendering aur JPEG callback separate paths hain. AOSP-style Camera1 apps JPEG ke saath RAW/postview callbacks bhi register kar sakti hain. Earlier hook in requests ko reject karta tha. Current fix JPEG ko allow karta hai, RAW unavailable notification deta hai aur bounded selected-media NV21 postview banata hai. Yeh actual RAW/DNG support nahi. Code fix compile ho chuka hai; VM saved-file validation ka current result VERIFICATION.md mein dekhein. Latest module build install karke affected target process force-stop/relaunch karein. Phir new thumbnail **aur persisted file** verify karein. Latest follow-up mein autofocus simulated source ke liye asynchronous hai aur JPEG worker preview drawing se separate hai, taake stopped preview ke peeche capture block na ho. Target card ka capture stage dekhein: requested, JPEG ready, delivered, ya failed. Delivered ka matlab target ki Gallery write verified nahi. Saath target ki Storage permission/free space check karein. JPEG callback delivered hona target ki own Gallery write success ka proof nahi.

### 12.5 Helper capture ke baad Gallery mein photo nahi

Helper validation-only hai; auto-save nahi karta. Success text/thumbnail uska output hai. Gallery ke liye Virtual Camera → Capture simulated photo, ya Cam tab → Capture use karein.

### 12.6 Buttons har kuch seconds grey/disabled hote hain

Older build diagnostics polling ko global busy state bana raha tha. Latest build background polling ko media controls se separate karta hai. Actual import/capture/configuration ke waqt temporary disable expected hai; plain status refresh ke waqt nahi.

### 12.7 Selected-app card text overlap ya cut hota hai

Latest target cards long package/status text ke mutabiq height leti hain. Latest APK guest ke andar installed hai confirm karein. System font size/display scaling aur screen width diagnostic report mein include karein.

### 12.8 Image par SIMULATED/Relocation top label aa raha hai

Latest build preview chips aur frame-path watermark remove karta hai. Old exported files apne aap change nahi honge; new capture banayein. Existing optional GPS stamp independent feature hai. Simulated provenance EXIF mein ab bhi preserved hai.

### 12.9 Image black, invalid ya import fail

Source device par fully downloaded ho, encrypted/cloud-only placeholder na ho. Smaller normal JPG/PNG try karein; photo-picker permission/file availability recheck karein. 512 MB limit aur free storage check karein. Private-copy missing ho to reselect karein. Failed import par previous selection retain honi chahiye.

### 12.10 Video decode fail, stutter ya device garam

Short, lower-resolution, device-supported MP4 use karein. Codec/container support manufacturer par depend karta hai. External hook roughly ten frames/second ka bounded demonstration hai; smooth high-FPS recording backend nahi. Competing camera apps close karein, loop/rotation simplify karein, OFF karke resources release karein.

### 12.11 Rotation/crop/mirror wrong

Rotation correction 0/90/180/270 test karein; source EXIF orientation bhi apply hoti hai. Preview aspect-ratio crop aur captured JPEG dimensions separately compare karein. Front-lens mirroring external target ki own display transform ke saath double mirror ho sakti hai. Exact OEM resolution/transform negotiation unverified hai; universally pixel-identical framing promise nahi.

### 12.12 Camera first-open unavailable ya another app busy

Camera permission check karein, competing apps close karein, foreground/tab-visible state restore karein. Internal ON par valid source required hai; missing source ko physical feed se silently replace nahi kiya jata. Physical mode OFF karke camera reopen/retry karein. VM host camera permission aur guest camera forwarding dono check karein.

### 12.13 Zygisk No / LSPosed installed but inactive

Guest Magisk settings mein Zygisk ON, correct flavor ZIP, clean VM restart aur manager activation check karein. Manager APK alone enough nahi. Tested old guest runtime ko unrelated latest modules se blindly upgrade na karein. Original LSPosed supported-version statement newer Android support prove nahi karti.

### 12.14 VM Restarting/core-process warning par stuck

Tested guest outer VM Settings → Restart VM se recover hua tha. Pehle wahi normal restart use karein; isay guaranteed recovery na samjhein. Guest root/module toggles unavailable/unresponsive hon to vendor recovery documentation/support chahiye. Reset/Repair/Restore/Delete se data loss ho sakta hai; first-line solution nahi.

### 12.15 OFF ke baad bhi target old frame dikhata hai

Target frozen cached preview dikha sakta hai. Camera screen close/reopen karein; zaroorat ho to target Force stop/relaunch. Relocation OFF aur target selection removal alag controls hain. Framework module disable/process restart strongest scoped fallback hai. Physical-camera restoration separately verify karein.

### 12.16 Capture time/source time wrong nazar aati hai

Device clock/time zone sahi karein aur **new** capture banayein. File manager modified-time aur EXIF capture-time alag fields ho sakte hain. Sharing apps metadata strip/rewrite kar sakti hain. Source original capture date separately retained hai; current capture event output creation time hai. Manual GPS-stamp display date/time control aur actual EXIF event time independent hain.

### 12.17 Mock location reset pending / real location unavailable

Device GPS/location ON, permission allowed aur real fix available hon. Mock-marked fixes reject hoti hain. Outdoor/open-sky test helpful ho sakta hai. VM sirf forwarded mock feed de raha ho to real reset fix available nahi ho sakti. Consent toggle OFF karke pending reset cancel kar sakte hain; app zero location invent nahi karegi.

### 12.18 Wi-Fi ADB slow ya device offline

Same network, current wireless-debugging port aur unlocked phone check karein. IP/port change ho sakte hain. Serial explicitly select karein. Transfer command complete hone aur APK hash match hone ka wait karein. Host installation ko guest installation mat samjhein. App data clear/uninstall network fix nahi hai.

## 13. Capture timestamps, privacy aur provenance

App-controlled JPEG mein capture press ke waqt clock snapshot li jati hai, import ke waqt nahi. JPEG EXIF DateTime, DateTimeDigitized, DateTimeOriginal, matching offset fields, millisecond subseconds, dimensions/orientation aur Software likhe jate hain. Date formatting JPEG EXIF-compatible hai; e.g. 2026:10:18 14:35:42 aur +05:00. Source original date description/provenance mein separately rehti hai; absent ho to unknown likha jata hai.

Software/UserComment output ko simulated/generated identify karte hain. Visible top watermark remove hone se provenance remove nahi hoti. Gallery original read-only rehta hai. Save retry same captured bytes/event time use karta hai. App-owned MediaStore fields consistent rakhne ki koshish hoti hai; third-party target apni metadata/file writing control karta hai.

Cam ka visible GPS stamp existing selected location use kar sakta hai. Isay source photograph ki original physical location ka proof na samjhein. Virtual JPEG writer automatic EXIF GPS injection nahi karta; optional simulated GPS metadata feature implemented claim nahi. App-generated video/MP4 creation-time export bhi implemented nahi.

## 14. Disable, rollback aur safe update

1. Virtual Camera switch OFF.
2. Target camera close/reopen karke physical behavior check.
3. Zaroorat ho to guest LSPosed mein Relocation module disable karein aur affected processes restart karein.
4. Existing mock location separately OFF karein agar usay bhi stop karna hai.
5. Module disable ke liye VM delete/root uninstall/host bootloader modification required nahi.
6. APK rollback signing/version compatibility require karta hai. Supported same-key update prefer karein; arbitrary downgrade/uninstall se settings loss ho sakta hai.
7. Personal media/guest data ka vendor-supported backup maintain karein. “Data clear” normal update step nahi.

## 15. Developer build aur test commands

Repository root se commands run karein. Existing Flutter SDK/pubspec constraints follow karein; random old Gradle/dependency versions copy na karein. Local configuration/secrets ko commit/share na karein.

    flutter pub get
    flutter analyze --no-pub
    flutter test --no-pub
    flutter test test/unit_tests.dart --no-pub
    android/gradlew -p android app:assembleDebug app:assembleDebugAndroidTest

JDK required ho to Android Studio ka suitable bundled JDK use karein. Flutter test commands sequential run karein. Physical device install/test:

    adb devices -l
    adb -s <serial> install -r build/app/outputs/apk/debug/app-debug.apk
    adb -s <serial> install -r build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
    adb -s <serial> shell am instrument -w -r com.relocation.app.test/androidx.test.runner.AndroidJUnitRunner

“-r” existing app ko update karta hai; signing match zaroori hai. Instrumentation success ke liye actual **OK (N tests)** dekhein. Host ADB install VM guest install nahi. Guest ka separately authorized ADB endpoint ho tabhi us guest serial ko directly target karein. [Android ADB guide](https://developer.android.com/tools/adb).

## 16. Har naye device ke liye acceptance checklist

| Test | Result record karein |
|---|---|
| Install/update | Device/Android/ABI, APK hash, same-key update, settings retained |
| Onboarding | Har permission + mock provider + battery check |
| Existing Map | Open/search/select/persistence/ON/OFF |
| Developer reset | Default OFF, consent ON→OFF, real-fix pending/success |
| Image | Import, preview, replace, restart restore, corrupt/missing source |
| Video | Codec/duration, looping, frame capture, pause/background behavior |
| Internal Cam | Preview, JPEG save, retry, existing stamp controls |
| JPEG metadata | Actual capture-event time, zone offset, simulated marker, original source unchanged |
| Module helper | Loaded state, preview, capture callback, front/rear, errors |
| External target | Exact package/version/API, fresh process, preview, saved JPEG, metadata stripping |
| Disable | OFF stops synthetic source; target physical feed restored |
| Performance | Competing camera app, rotation, small screen, background/foreground |

**Status record template:** date; host model/API; VM/version/guest API; framework/runtime versions; Relocation APK hash; target package/version; camera API; preview pass/fail; capture callback pass/fail; saved-file pass/fail; OFF restore pass/fail; error message; tested/unverified distinction.

Current executed build/test/device results and later capture-fix verification live in [VERIFICATION.md](VERIFICATION.md). A host test pass does not prove another manufacturer's camera compatibility.

## 17. Bug report mein kya bhejein?

Exact screen/app name, Android/VM versions, selected backend, module loaded/status, target package/version, source image vs video, Capture ke baad exact error/path, free storage, relevant permissions, aur OFF/restart result. Personal gallery paths/media, account tokens ya unrelated full logs share na karein. Small redacted diagnostic message enough hai. “Preview works but no saved file” ko preview/callback/Gallery-write teen results mein describe karein.

## 18. Architecture aur reference notes

Flutter UI ka shared VirtualCameraController Virtual Camera aur Cam state synchronize karta hai. Kotlin bridge media import, capability detection, frame rendering/capture/metadata/export handle karta hai. Embedded optional Camera1 hook normal app startup se independently framework mein load hota hai. Scoped read-only provider selected source ko authorized target UID/package aur explicit ON/allowlist se gate karta hai. Framework/root access hints ko active feed proof nahi banaya gaya.

Camera1 design reviewed MIT reference [Yaahua/vcam](https://github.com/Yaahua/vcam) se informed hai; attribution notice APK assets mein included hai. Separate VCAM app dependency nahi. CamSwap GPL source linked/reused claim nahi. Detailed technical behavior: [RELOCATION_CAMERA_MODULE.md](RELOCATION_CAMERA_MODULE.md), [NATIVE_CAMERA_API.md](NATIVE_CAMERA_API.md).

Use sirf apne authorized device/apps ke testing/demonstration ke liye karein. Signing, protected-camera, identity/liveness, attestation ya anti-tampering bypass supported feature nahi. Unsupported target par internal fallback Relocation ke andar rehta hai; target ko chupke se supported nahi banata.
