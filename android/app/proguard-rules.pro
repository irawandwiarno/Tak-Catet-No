# ML Kit Text Recognition: plugin merujuk modul bahasa lain (Mandarin, Jepang,
# Korea, Devanagari) yang sengaja TIDAK disertakan; hanya model Latin yang
# di-bundle. Tanpa aturan ini R8 gagal karena kelas opsional itu tidak ada.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit membuat komponen & logger internalnya lewat refleksi. Tanpa keep,
# R8 (full mode) menghapus/menyederhanakan kelas tsb sehingga saat membaca
# gambar muncul NullPointerException "getClass() on a null object reference".
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google_mlkit_** { *; }
