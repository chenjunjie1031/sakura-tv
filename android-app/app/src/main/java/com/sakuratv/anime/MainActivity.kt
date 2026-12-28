package com.sakuratv.anime

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.sakuratv.anime.ui.SakuraAppRoot
import com.sakuratv.anime.ui.SakuraTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            SakuraTheme {
                SakuraAppRoot()
            }
        }
    }
}
