package de.codivo.wearableconnectivity.example

import android.app.Activity
import android.os.Bundle
import android.util.Log
import android.widget.Button
import android.widget.CheckBox
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import de.codivo.wearableconnectivity.ObjectType
import de.codivo.wearableconnectivity.objects
import de.codivo.wearableconnectivity.transferObject
import example.GreetingOuterClass.Greeting
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import java.io.File
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import kotlin.random.Random

/**
 * Native Wear OS counterpart of the example app, on the Kotlin library. Every action and every
 * received item writes one `[watch]` log line.
 */
class MainActivity : Activity() {
    private val connectivity by lazy { (application as ExampleApp).connectivity }
    private val greetingType = ObjectType("example.Greeting", Greeting.parser())
    private val scope = MainScope()
    private lateinit var log: TextView
    private lateinit var replyToMessages: CheckBox
    private var objectCount = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(24, 48, 24, 48) }
        replyToMessages = CheckBox(this).apply { text = "Reply to messages"; isChecked = true }
        column.addView(replyToMessages)
        fun button(name: String, action: suspend () -> Any?) = column.addView(Button(this).apply {
            text = name
            setOnClickListener { run(name, action) }
        })
        button("sendMessage") { connectivity.sendMessage(mapOf("text" to "watch ${now()}")) }
        button("sendMessage + reply") { connectivity.sendMessageWithReply(mapOf("text" to "watch ${now()}")) }
        button("updateApplicationContext") { connectivity.updateApplicationContext(mapOf("text" to "watch ${now()}")) }
        button("transferUserInfo") { connectivity.transferUserInfo(mapOf("text" to "watch ${now()}")) }
        button("transferFile 1 MB") {
            val file = File(cacheDir, "watch_sample.bin").apply { writeBytes(Random.nextBytes(1 shl 20)) }
            connectivity.transferFile(file, mapOf("name" to "watch sample"))
        }
        button("transferObject") {
            val greeting = Greeting.newBuilder().setText("Hello phone").setSender("watch").setCount(++objectCount).build()
            connectivity.transferObject(greetingType, greeting)
        }
        log = TextView(this).apply { textSize = 11f }
        column.addView(log)
        setContentView(ScrollView(this).apply { addView(column) })

        // Collect before activate(): queued user info and files arrive right after it.
        on(connectivity.reachability, "reachable")
        on(connectivity.applicationContexts, "applicationContext")
        on(connectivity.userInfos, "userInfo")
        on(connectivity.fileTransfers, "fileTransfer")
        on(connectivity.files, "file")
        on(connectivity.storedFiles, "storedFile")
        on(connectivity.objects(greetingType), "object")
        on(connectivity.errors, "error")
        scope.launch {
            connectivity.messages.collect { message ->
                write("message: ${message.data} expectsReply: ${message.expectsReply}")
                if (message.expectsReply && replyToMessages.isChecked) {
                    // Lets the phone test its reply timeout.
                    val delaySeconds = if (message.data["delayReply"] == true) 3 else 0
                    delay(delaySeconds * 1000L)
                    run("reply after $delaySeconds s") { message.reply(mapOf("echo" to message.data)) }
                }
            }
        }
        run("activate") { connectivity.activate() }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun <T> on(flow: Flow<T>, name: String) {
        scope.launch { flow.collect { write("$name: $it") } }
    }

    private fun run(name: String, action: suspend () -> Any?) {
        scope.launch {
            try {
                write("$name -> ${action() ?: "done"}")
            } catch (e: Exception) {
                write("$name failed: $e")
            }
        }
    }

    private fun write(line: String) {
        Log.i("WearNativeExample", "[watch] $line")
        log.text = "$line\n${log.text}"
    }

    private fun now() = LocalTime.now().format(DateTimeFormatter.ISO_LOCAL_TIME).take(8)
}
