# Arah desain Bingkai

Dial: ENERGY 2 / RHYTHM 2 / MOTION 1

**Untuk siapa:** tamu pernikahan yang memakai layar ini sekali, tanpa dibantu, dan kru yang mengoperasikannya semalaman.

**Karakter:** kamar gelap foto. Layar tamu hampir hitam supaya foto menjadi satu-satunya yang terang di ruangan.

## Keputusan dan alasannya

| Keputusan | Alasan |
|---|---|
| Layar tamu gelap | Foto dan frame putih langsung menonjol, dan layar tidak menyilaukan di aula yang redup. |
| Layar kru mengikuti tema iOS | Kru bekerja di siang dan malam hari. |
| Satu aksen merah lampu pengaman | Hanya untuk aksi utama dan foto yang sedang diambil, jadi tamu selalu tahu tombol berikutnya. |
| Huruf serif bawaan iOS untuk nama acara dan angka hitung mundur | Senada dengan undangan pernikahan. Teks kerja memakai huruf sistem supaya cepat dibaca. |
| Motif lembar kontak | Satu kotak per foto yang terisi begitu foto masuk. Tamu tahu sudah foto keberapa, dan kru melihat hasil dengan cara yang sama. |
| Tumpukan cetakan di layar awal | Isinya frame acara itu sendiri, jadi tamu melihat apa yang akan dibawa pulang. |
| Bayangan hanya di tumpukan cetakan dan hasil | Menandai kertas yang bertumpuk. Tombol dan panel tetap datar. |
| Sudut 12 pt untuk tombol, siku untuk foto | Cetakan foto bersudut siku; yang bulat berarti bisa ditekan. |
| Cek kamera menjadi layar sendiri | Menjawab satu pertanyaan kru sebelum acara: apakah foto dari kamera sampai ke iPhone? Status dan tombol uji di atas, setelan kamera di bawahnya. |
| Abu teks 72% dari hitam atau putih | Abu bawaan iOS tidak mencapai kontras 4,5:1 di latar kartu. |
| Nama kolom isian selalu terlihat | Contoh isian hilang begitu diketik, sedangkan kru sering kembali mengecek setelan. |
| Tanpa animasi hias | Gerak hanya dari hitung mundur, supaya perhatian tetap ke kamera. |

## Tata letak

Keputusan tata letak memakai ruang yang tersedia, bukan jenis perangkat, jadi Split View iPad dan ukuran iPhone baru ikut tertangani. Aturannya ada di `StageLayout` dan punya tes sendiri.

| Ruang | Contoh | Susunan |
|---|---|---|
| Tegak | iPhone, iPad berdiri | Foto di atas, tombol di bawah dekat ibu jari |
| Melebar | iPad di stan, iPhone rebah | Foto di kiri setinggi layar, panel tombol di kanan |
| Melebar dan pendek | iPhone rebah | Pilihan bisa digulir, tombol utama tetap diam di bawahnya, daftar hasil menjadi satu baris |
| Lapang | iPad | Pilihan frame menjadi kisi, huruf dan tombol membesar karena tamu berdiri lebih jauh |

Tombol minimal 52 pt. Batas dari Apple 44 pt.
