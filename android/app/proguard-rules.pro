# Parity: keep what reflection/JNI users need. OkHttp and Compose ship their own consumer rules.
-dontwarn okhttp3.internal.platform.**
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
