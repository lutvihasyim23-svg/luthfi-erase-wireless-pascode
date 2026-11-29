# LUTHFI WIRELES ERASE PASCODE V1.1 — macOS build

Aplikasi macOS **LUTHFI WIRELES ERASE PASCODE V1.1** (SwiftUI + tool C) dengan GitHub Actions untuk menghasilkan `.pkg` universal.

- Nama app: **LUTHFI WIRELES ERASE PASCODE V1.1**
- Subjudul: **Chipset A17+ suport**
- Versi: **1.1**
- UI: **English**, polos, tanpa efek warna-warni
- Target: **macOS 11 Big Sur+**
- Build: **universal (`arm64` + `x86_64`)**
- Logo: `assets/logo.png` (LUTHFI TEAM, padding persegi) — ikon app + header
- Kontak: tombol WhatsApp kecil -> `https://wa.me/6281515202229`
- Fungsi: Scan BLE -> UUID -> kode 6 digit -> konfirmasi pemilik -> satu perintah EACS
- Lisensi: token Ed25519 offline dari Worker LUTHFI, expired = Erase terkunci
- Tidak ada bypass Activation Lock

## Isi repo

```
.github/workflows/build-macos.yml   Workflow GitHub Actions
Sources/LuthfiEraseWireless/        UI + license gate
src/                                Tool C (probe, basicconfig, eacs, eacs_gui)
resources/                          Info.plist app + tool
assets/logo.png                     Logo LUTHFI TEAM
assets/WhatsApp.png                 Ikon kontak WhatsApp
build.sh                            Skrip build lokal/CI
HOW-TO-USE.txt                      Panduan pengguna
```

## Build

1. Push ke `main` atau jalankan manual lewat tab **Actions -> Build macOS PKG -> Run workflow**.
2. Download artifact **LUTHFI-WIRELES-ERASE-PASCODE-V1.1-pkg**.
3. Ekstrak ZIP -> `LUTHFI WIRELES ERASE PASCODE V1.1.pkg`.

## Catatan

- Ad-hoc signed. Di Mac, klik kanan app -> **Open** jika diblokir Gatekeeper.
- Hanya untuk perangkat milik sendiri. Kode 6 digit muncul di layar Recovery.
- Jangan ulang tombol Erase jika perintah timeout atau koneksi putus.
