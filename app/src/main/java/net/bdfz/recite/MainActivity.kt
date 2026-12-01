package net.bdfz.recite

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.material3.windowsizeclass.ExperimentalMaterial3WindowSizeClassApi
import androidx.compose.material3.windowsizeclass.calculateWindowSizeClass
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import net.bdfz.recite.ui.LangLangTheme
import net.bdfz.recite.ui.ReciteApp
import net.bdfz.recite.ui.ReciteViewModel

class MainActivity : ComponentActivity() {
    private val viewModel: ReciteViewModel by viewModels()

    @OptIn(ExperimentalMaterial3WindowSizeClassApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        lifecycle.addObserver(
            LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_RESUME) viewModel.onForeground()
            },
        )
        setContent {
            LangLangTheme {
                ReciteApp(
                    viewModel = viewModel,
                    windowSizeClass = calculateWindowSizeClass(this),
                    onForumSignIn = ::launchForumSignIn,
                )
            }
        }
        // A recreated activity still holds the intent that first started it; only a fresh start
        // may act on it. A callback that reaches a running activity arrives through onNewIntent.
        if (savedInstanceState == null) handleForumSignInCallback(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleForumSignInCallback(intent)
    }

    private fun handleForumSignInCallback(intent: Intent?) {
        if (intent?.action != ACTION_FORUM_SIGN_IN_CALLBACK) return
        viewModel.handleForumSignInCallback(intent.dataString)
    }

    private fun launchForumSignIn() {
        lifecycleScope.launch {
            val address = viewModel.beginForumSignIn() ?: return@launch
            if (!openInBrowser(address.toUri())) viewModel.onForumSignInBrowserUnavailable()
        }
    }

    /** Prefers a Custom Tab; falls back to whatever can view a web address. */
    private fun openInBrowser(address: Uri): Boolean =
        started {
            CustomTabsIntent.Builder()
                .setShowTitle(true)
                .setShareState(CustomTabsIntent.SHARE_STATE_OFF)
                .build()
                .launchUrl(this, address)
        } || started {
            startActivity(Intent(Intent.ACTION_VIEW, address).addCategory(Intent.CATEGORY_BROWSABLE))
        }

    private inline fun started(start: () -> Unit): Boolean = try {
        start()
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    companion object {
        const val ACTION_FORUM_SIGN_IN_CALLBACK = "net.bdfz.recite.action.FORUM_SIGN_IN_CALLBACK"
    }
}
