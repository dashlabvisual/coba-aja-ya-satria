# Bingkai

Aplikasi photobooth untuk iPhone dan iPad. Foto dari kamera yang tersambung kabel langsung muncul dengan frame, terunggah ke Google Drive, dan bisa dicetak di ukuran kertas pilihan.

```
Kamera --kabel--> iPhone --> frame + filter --> layar hasil
                                             |-> Google Drive (otomatis) --> QR untuk tamu
                                             '-> printer AirPrint (4R, strip, ukuran lain)
```

## Status

Logika inti (tata letak, ukuran kertas, alur booth, antrean upload, perintah kamera) punya tes otomatis yang lulus. Kode aplikasi iOS baru diperiksa tipenya terhadap tiruan framework Apple di Linux; **belum pernah dikompilasi di Xcode maupun dicoba dengan kamera, printer, atau akun Google sungguhan**. Lakukan [uji sebelum acara](#uji-sebelum-acara) dulu.

## Yang dibutuhkan

- Mac dengan Xcode 16 atau lebih baru, iPhone/iPad dengan iOS 16 atau lebih baru
- Akun Google dan proyek Google Cloud (gratis)
- Kabel yang tepat:

| iPhone | Penghubung ke kamera |
| --- | --- |
| Port Lightning (iPhone 14 ke bawah) | Apple Lightning to USB Camera Adapter + kabel USB kamera, atau kabel USB-C ke Lightning yang ditandai **OTG** |
| Port USB-C (iPhone 15 ke atas) | Kabel data USB-C ke USB-C biasa |

Kabel pengisi daya USB-C ke Lightning biasa tidak akan membuat iPhone membaca kamera.

## Memasang di iPhone

1. Buka `Bingkai.xcodeproj`.
2. Pilih target **Bingkai**, tab **Signing & Capabilities**, lalu pilih Team Anda.
3. Ganti Bundle Identifier bila `com.dashlabvisual.bingkai` tidak bisa dipakai (nilainya ada di `Config/App.xcconfig`).
4. Pilih iPhone Anda dan tekan Run.

Untuk mencoba tanpa kamera, pilih sumber foto **Simulasi (tanpa kamera)** di layar acara. Ini juga berjalan di Simulator.

## Menyambungkan Google Drive

Sekali saja, di [Google Cloud Console](https://console.cloud.google.com):

1. Buat proyek, lalu aktifkan **Google Drive API** di APIs & Services > Library.
2. Isi layar persetujuan OAuth (OAuth consent screen / Google Auth Platform), jenis pengguna **External**, dan tambahkan scope `.../auth/drive.file`.
3. Ubah status aplikasi dari Testing ke **In production**. Selama masih Testing, login kedaluwarsa setiap 7 hari dan upload bisa berhenti di tengah acara.
4. Buat **OAuth client ID** jenis **iOS** dengan Bundle ID yang sama persis dengan di Xcode.
5. Salin Client ID ke Pengaturan > Google Drive di aplikasi, atau simpan di `Config/Local.xcconfig` (tidak ikut ter-commit):

   ```
   GOOGLE_CLIENT_ID = 1234-abcd.apps.googleusercontent.com
   ```

6. Tekan **Masuk dengan Google** dan centang izin Drive.

Scope `drive.file` hanya memberi akses ke berkas yang dibuat Bingkai sendiri.

### Siapa yang bisa melihat foto

- **QR untuk tamu menyala** (bawaan): folder sesi itu bisa dibuka oleh **siapa pun yang punya tautannya**. Folder sesi lain dan folder acara tetap tertutup.
- **QR untuk tamu mati**: semua berkas hanya bisa dibuka akun Google Anda, sampai Anda membagikannya sendiri.

Pengaturannya ada per acara, di Ubah acara > Google Drive.

## Alur di hari acara

1. **Buat acara**: nama, tanggal, frame, kertas, susunan folder.
2. Cek bagian **Kesiapan**: sumber foto, Google Drive, printer.
3. Mulai salah satu mode:
   - **Live** untuk fotografer. Tiap foto langsung diberi frame, dan frame dipilih otomatis menurut foto lanskap atau potret.
   - **Booth** untuk tamu. Pilih frame, hitung mundur, tinjau atau ulangi, lalu hasil dengan QR, cetak, dan bagikan. Keluar memakai PIN operator.
4. Bila internet putus, foto tetap diproses. Upload berjalan sendiri saat koneksi kembali.

Aplikasi perlu tetap terbuka selama upload; iOS hanya memberi waktu singkat di latar belakang.

Foto lama di kartu tidak diimpor. Kosongkan kartu sebelum acara supaya kamera cepat siap. Untuk mengunci perangkat sepenuhnya di mode Booth, nyalakan **Akses Terpandu** iOS.

## Membuat frame sendiri

Rancang di Canva, Photoshop, atau lainnya, lalu ekspor **PNG transparan**. Area transparan otomatis dikenali sebagai tempat foto.

| Ukuran | Piksel potret (300 dpi) |
| --- | --- |
| 4R | 1200 x 1800 |
| Strip 2x6 | 600 x 1800 |
| 5R | 1500 x 2100 |
| 6R | 1800 x 2400 |

Untuk lanskap, balik angkanya. Impor lewat Frame > Frame baru. Posisi foto dan teks bisa digeser di editor, dan teks boleh berisi `{acara}`, `{tanggal}`, `{jam}`, `{sesi}`.

## Cetak

Cetak memakai AirPrint. Printer foto tanpa AirPrint (banyak printer dye-sub booth) butuh server cetak AirPrint, misalnya komputer yang membagikan printer.

- Strip 2x6 dicetak dua sekaligus di kertas 4R, tinggal dipotong di tengah.
- **Koreksi tepi** mengatur garis putih atau teks yang terpotong.
- Cetak otomatis langsung ke printer butuh printer yang sudah dipilih di layar acara.

## Uji sebelum acara

- [ ] Kamera terbaca dan foto baru muncul berframe
- [ ] Tombol **Ambil foto** menekan shutter kamera. Bila tidak muncul, tekan shutter di kamera; foto tetap masuk
- [ ] Hasil muncul di Google Drive dan QR terbuka dari HP lain yang tidak login
- [ ] Satu lembar dicetak, dan ukuran serta tepinya pas
- [ ] Matikan WiFi, ambil dua foto, nyalakan lagi, dan pastikan keduanya terunggah
- [ ] Baterai: kabel kamera memakai port iPhone, jadi siapkan pengisi daya nirkabel atau adapter dengan port daya

## Batasan

- Tidak ada live view dari kamera DSLR/mirrorless. Pratinjau langsung hanya ada bila sumbernya kamera iPhone.
- Shutter dari aplikasi memakai perintah PTP Canon, Nikon, dan PTP standar. Dukungannya berbeda tiap model, dan sebagian kamera (sering kali Sony) mengunci pemotretan selama tersambung USB.
- RAW+JPEG: hanya JPEG yang diambil. RAW saja dibaca bila modelnya didukung iOS.
- Belum ada video atau boomerang. Sesi dengan lebih dari satu foto bisa dibuatkan GIF.
- Frame tersimpan di tiap perangkat dan belum tersinkron antar-iPhone.

## Susunan kode

- `Packages/BingkaiCore`: logika murni tanpa UI. Tes: `swift test --package-path Packages/BingkaiCore` (macOS atau Linux)
- `App/Camera`: kamera kabel (ImageCaptureCore), kamera iPhone, simulasi
- `App/Imaging`: pembaca foto, penyusun frame, filter, GIF
- `App/Services`: Google, antrean upload, cetak, penyimpanan
- `App/Studio.swift`: penghubung foto masuk, hasil, upload, dan cetak
- `App/Views`: layar SwiftUI
- `AppTests`: tes gambar dan alur aplikasi, dijalankan di Simulator
- `.github/workflows/bingkai-ios.yml` (di akar repo): build dan tes di macOS setiap push

Foto asli dan hasil juga tersimpan di aplikasi Berkas > Di iPhone Saya > Bingkai > Acara.
