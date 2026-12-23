# Room generated implementations are loaded by reflection.
-keep class com.z50iiconnect.app.data.AppDatabase_Impl { *; }
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keepclassmembers class * extends androidx.room.RoomDatabase { *; }
-keep class * extends androidx.room.RoomDatabase_Impl { *; }
-keep @androidx.room.Entity class * { *; }

# WorkManager instantiates workers by class name.
-keep class com.z50iiconnect.app.service.RecoveryWorker { <init>(...); *; }
-keep class com.z50iiconnect.app.service.TransferService { *; }

# Kotlin metadata is used by reflection in a few AndroidX libraries.
-keepattributes *Annotation*, InnerClasses, Signature, Exceptions

# Keep enum values used by Room string converters.
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Coil / OkHttp optional reflection hooks (silence warnings if absent).
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.bouncycastle.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**