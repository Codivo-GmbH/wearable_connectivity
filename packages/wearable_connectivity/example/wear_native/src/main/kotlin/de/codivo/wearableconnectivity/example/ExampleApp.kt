package de.codivo.wearableconnectivity.example

import android.app.Application
import de.codivo.wearableconnectivity.WearableConnectivity
import de.codivo.wearableconnectivity.create

/** Holds the one [WearableConnectivity] instance of the process. */
class ExampleApp : Application() {
    val connectivity by lazy { WearableConnectivity.create(this) }
}
