package app.koma.reader.mihon

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChildFirstPathClassLoaderTest {
    @Test
    fun keepsHostAndAbiPackagesParentFirst() {
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("java.lang.String"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("javax.net.ssl.SSLSocket"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("android.os.Bundle"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("androidx.preference.Preference"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("kotlin.jvm.functions.Function1"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("kotlinx.coroutines.Job"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("eu.kanade.tachiyomi.source.Source"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("app.koma.reader.mihon.Host"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("okhttp3.OkHttpClient"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("okio.Buffer"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("org.jsoup.Jsoup"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("rx.Observable"))
        assertTrue(ChildFirstPathClassLoader.isParentFirstPackage("uy.kohesive.injekt.Injekt"))
    }

    @Test
    fun routesExtensionBundledLibrariesChildFirst() {
        assertFalse(ChildFirstPathClassLoader.isParentFirstPackage("com.google.gson.Gson"))
        assertFalse(ChildFirstPathClassLoader.isParentFirstPackage("app.cash.quickjs.QuickJs"))
        assertFalse(ChildFirstPathClassLoader.isParentFirstPackage("eu.kanade.tachiyomi.extension.en.example.Example"))
    }
}
