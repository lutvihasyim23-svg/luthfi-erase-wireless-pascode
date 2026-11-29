# LUTHFI WIRELES ERASE PASCODE V1.1 ? REGISTRASI | macOS build

Aplikasi macOS **LUTHFI WIRELES ERASE PASCODE V1.1** (SwiftUI + helper C) edisi **REGISTRASI**.

- Nama app: **LUTHFI WIRELES ERASE PASCODE V1.1**
- Subjudul: **Chipset A17+ supported**
- Edisi: **REGISTRASI** ? Erase hanya aktif setelah Mac Serial disetujui
- UI: English, polos, model native/Cuan-like, tanpa checkbox owner
- Tombol: **Start Scan | Selftest | Reboot | Erase All Content**
- Target: **macOS 11 Big Sur+**
- Build: **universal (`arm64` + `x86_64`)**, ad-hoc signed, tidak notarized
- Logo: `assets/logo.png` ? ikon app + header
- Kontak: tombol WhatsApp kecil -> `https://wa.me/6281515202229`
- REGISTRASI: server `https://luthfi-license.mzvalent487.workers.dev`, admin `/admin`
- Kunci REGISTRASI: **Mac Serial** (`IOPlatformSerialNumber`), bukan UUID BLE
- UUID BLE hanya dipakai sebagai target koneksi Erase/Reboot
- Tidak ada bypass Activation Lock

## Alur

1. Start Scan -> pilih otomatis perangkat **RECOVERY** terdekat (`actionType 37`, RSSI terkuat).
2. Reboot atau Erase All Content -> helper terhubung ke UUID terpilih.
3. HP/iPad menampilkan kode 6 digit.
4. Dialog **Authentication Required** -> masukkan kode -> **Verify** (atau **Cancel**).
5. Helper mengirim **satu** perintah: `NeRDCommandReboot` atau `NeRDCommandEACS`.

## Isi repo

```
.github/workflows/build-macos.yml   Workflow GitHub Actions
Sources/LuthfiEraseWireless/        UI + REGISTRASI gate
src/                                Helper C (probe, basicconfig, eacs, eacs_gui)
resources/                          Info.plist app + tool
assets/logo.png                     Logo LUTHFI TEAM
assets/WhatsApp.png                 Ikon kontak WhatsApp
build.sh                            Skrip build lokal/CI
HOW-TO-USE.txt                      Panduan pengguna
REGISTRASI-SETUP.txt                Catatan server REGISTRASI
```

## Build

1. Push ke `main` atau jalankan **Actions -> Build macOS PKG -> Run workflow**.
2. Download artifact **LUTHFI-WIRELES-ERASE-PASCODE-V1.1-REGISTRASI-pkg**.
3. Ekstrak -> `LUTHFI WIRELES ERASE PASCODE V1.1 - REGISTRASI.pkg`.

## Catatan

- Di Mac, klik kanan app/pkg -> **Open** jika diblokir Gatekeeper.
- Untuk perangkat sendiri saja. Jangan ulangi Erase jika timeout.
