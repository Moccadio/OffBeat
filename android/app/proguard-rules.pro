# Kuromoji (romanized lyrics) loads its dictionary and classes by name.
-keep class com.atilika.kuromoji.** { *; }

# Unpacking Python (YtDlp.kt): it makes these by their class, which R8 can't see
# and turned abstract; the app closed on the first search.
-keep class org.apache.commons.compress.archivers.zip.** { *; }
