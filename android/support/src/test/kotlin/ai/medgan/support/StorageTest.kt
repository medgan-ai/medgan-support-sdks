package ai.medgan.support

import ai.medgan.support.internal.IdentityStore
import ai.medgan.support.internal.MemoryStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StorageTest {
    @Test
    fun anonymousIdIsCreatedOnceAndKept() {
        var calls = 0
        val backing = MemoryStore()
        val identity = IdentityStore(backing, "slot") {
            calls += 1
            TEST_ANONYMOUS
        }
        assertEquals(TEST_ANONYMOUS, identity.anonymousId)
        assertEquals(TEST_ANONYMOUS, identity.anonymousId)
        assertEquals(1, calls)
        assertEquals(TEST_ANONYMOUS, backing.read("mgs.slot.anon"))
        assertEquals(TEST_ANONYMOUS, IdentityStore(backing, "slot") { "unused" }.anonymousId)
    }

    @Test
    fun invalidSavedIdIsReplaced() {
        val backing = MemoryStore()
        backing.write("mgs.slot.anon", "SHORT")
        assertEquals(TEST_ANONYMOUS, IdentityStore(backing, "slot") { TEST_ANONYMOUS }.anonymousId)
        assertEquals(TEST_ANONYMOUS, backing.read("mgs.slot.anon"))
    }

    @Test
    fun failingStoreKeepsTheIdForThisLaunch() {
        var calls = 0
        val identity = IdentityStore(FailingStore(), "slot") {
            calls += 1
            TEST_ANONYMOUS
        }
        assertEquals(TEST_ANONYMOUS, identity.anonymousId)
        assertEquals(TEST_ANONYMOUS, identity.anonymousId)
        assertEquals(1, calls)
    }

    @Test
    fun workspacesAreKeptApart() {
        val backing = MemoryStore()
        val a = IdentityStore(backing, "a") { "a".repeat(32) }
        val b = IdentityStore(backing, "b") { "b".repeat(32) }
        assertNotEquals(a.anonymousId, b.anonymousId)
    }

    @Test
    fun randomIdsAre32LowercaseHex() {
        val id = IdentityStore.randomHex()
        assertTrue(Regex("^[0-9a-f]{32}$").matches(id))
        assertTrue(IdentityStore.isAnonymousId(id))
        assertNotEquals(id, IdentityStore.randomHex())
    }
}
