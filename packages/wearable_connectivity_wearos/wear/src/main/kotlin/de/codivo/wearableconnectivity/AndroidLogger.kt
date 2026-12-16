package de.codivo.wearableconnectivity

import android.util.Log

internal object AndroidLogger : Logger {
    private const val TAG = "WearableConnectivity"

    override fun debug(message: String) {
        Log.d(TAG, message)
    }

    override fun warn(message: String, error: Throwable?) {
        Log.w(TAG, message, error)
    }
}
