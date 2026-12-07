# Room creates generated database implementations through reflection. R8 cannot
# infer that WorkManager needs this constructor during AndroidX Startup.
-keep class androidx.work.impl.WorkDatabase_Impl {
    public <init>();
}

# Keep the same contract for any other Room database introduced by a plugin.
-keepclassmembers class * extends androidx.room.RoomDatabase {
    public <init>();
}

# Horizontal class merging erases the nullable LogSessionId field to Object and
# inserts a check-cast to this API 31 type, crashing video exports on older Android.
# Preserve this factory's field types while allowing the rest of Media3 to optimize.
-keep,allowobfuscation class androidx.media3.transformer.ExoPlayerAssetLoader$Factory {
    *;
}
