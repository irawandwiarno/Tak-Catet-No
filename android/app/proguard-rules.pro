# ML Kit Text Recognition: plugin merujuk modul bahasa lain (Mandarin, Jepang,
# Korea, Devanagari) yang sengaja TIDAK disertakan; hanya model Latin yang
# di-bundle. Tanpa aturan ini R8 gagal karena kelas opsional itu tidak ada.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
