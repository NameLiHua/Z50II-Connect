package com.z50iiconnect.app

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache
import coil.request.CachePolicy
import com.z50iiconnect.app.service.Notifications
import com.z50iiconnect.app.service.RecoveryWorker

class Z50App : Application(), ImageLoaderFactory {
    override fun onCreate() {
        super.onCreate()
        Notifications.createChannels(this)
        AppGraph.get(this)
        RecoveryWorker.schedule(this)
    }

    override fun newImageLoader(): ImageLoader {
        return ImageLoader.Builder(this)
            .memoryCache {
                MemoryCache.Builder(this)
                    .maxSizePercent(0.25)
                    .build()
            }
            // Thumbnails already live in our own durable LRU disk cache; avoid a second copy in Coil.
            .diskCache(null as DiskCache?)
            .diskCachePolicy(CachePolicy.DISABLED)
            .memoryCachePolicy(CachePolicy.ENABLED)
            .crossfade(false)
            .build()
    }
}