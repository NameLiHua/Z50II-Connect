package com.z50iiconnect.ptp

import com.z50iiconnect.ptp.demo.DemoMedia
import com.z50iiconnect.ptp.demo.DemoPtpServer
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class PtpIpClientTest {

    private fun newClient(
        server: DemoPtpServer,
        guid: ByteArray = PtpIpClient.DEFAULT_GUID,
        onEvent: (PtpEvent) -> Unit = {},
        onDisconnect: (Throwable?) -> Unit = {},
    ) = PtpIpClient(
        host = server.host,
        port = server.port,
        guid = guid,
        connectTimeoutMs = 3_000,
        readTimeoutMs = 5_000,
        onEvent = onEvent,
        onDisconnect = onDisconnect,
    )

    @Test
    fun handshakeEnumerationAndThumbnails() {
        DemoPtpServer(initialObjects = 20).use { server ->
            server.start()
            newClient(server).use { client ->
                val ack = client.connect()
                assertEquals("NIKON Z 50II", ack.cameraName)
                assertTrue(ack.connectionNumber >= 1)
                assertEquals(16, ack.cameraGuid.size)
                assertTrue(client.eventsAvailable)
                client.openSession()

                val info = client.getDeviceInfo()
                assertEquals("NIKON Z 50II", info.model)
                assertEquals("C 1.11", info.deviceVersion)
                assertTrue(info.supportsOperation(Ptp.OP_GET_PARTIAL_OBJECT))
                assertTrue(info.supportsOperation(Ptp.OP_NIKON_LARGE_THUMB))
                assertTrue(info.supportsEvent(Ptp.EVENT_OBJECT_ADDED))

                val storageIds = client.getStorageIds()
                assertTrue(DemoPtpServer.CARD_STORAGE_ID in storageIds)
                assertEquals(listOf(DemoPtpServer.CARD_STORAGE_ID), client.getNikonStorageIds())

                val card = client.getStorageInfo(DemoPtpServer.CARD_STORAGE_ID)
                assertEquals("Z50II-128G", card.volumeLabel)
                assertTrue(card.isUsableCard)
                assertTrue(client.getStorageInfo(0xFFFFFFFFL).isSdram)

                val handles = client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID, 0, 0)
                assertEquals(20, handles.size)
                assertEquals((1..20).toList(), handles.sorted())

                val locked = client.getObjectInfo(17)
                assertTrue(locked.isProtected)
                assertEquals("DSC_0017.HEIF", locked.filename)
                assertEquals(Ptp.FORMAT_HEIF, locked.format)
                assertTrue(locked.compressedSize > 100_000)

                val thumb = client.getThumb(17)
                assertEquals(0xFF, thumb[0].toInt() and 0xFF)
                assertEquals(0xD8, thumb[1].toInt() and 0xFF)
                val large = client.getLargeThumbnail(17)
                assertTrue(large.size > thumb.size)

                val sink = ByteArrayOutputStream()
                val written = client.getObject(17, sink)
                val obj = server.snapshotObjects().first { it.handle == 17 }
                assertEquals(obj.size, written)
                assertContentEquals(DemoMedia.range(obj, 0, obj.size.toInt()), sink.toByteArray())
            }
        }
    }

    @Test
    fun deleteObjectClearsProtectionBeforeDeletingWhenNeeded() {
        DemoPtpServer(initialObjects = 0).use { server ->
            val plain = server.addPhoto(ext = "JPG", forceProtected = false)
            val locked = server.addPhoto(ext = "NEF", forceProtected = true)
            server.start()
            newClient(server).use { client ->
                client.connect()
                client.openSession()
                client.deleteObject(plain)
                assertTrue(plain !in server.snapshotHandles())
                client.deleteObject(locked)
                assertTrue(locked !in server.snapshotHandles())
            }
        }
    }

    @Test
    fun smartDevicePairingRegistersThisPhone() {
        DemoPtpServer(initialObjects = 4).use { server ->
            server.start()
            newClient(server).use { client ->
                client.connect()
                client.openSession()
                val info = client.getDeviceInfo()
                assertTrue(info.supportsOperation(Ptp.OP_NIKON_PAIRING_MODE))
                assertTrue(!server.paired)
                assertEquals("1472", client.pairAsSmartDevice())
                assertTrue(server.paired)
                assertTrue(!server.pairingMode)
                assertEquals(1, server.pairingCompleteCount)
            }
        }
    }

    @Test
    fun partialDownloadResumesAfterForcedDrop() {
        DemoPtpServer(initialObjects = 20).use { server ->
            server.start()
            val target = server.snapshotObjects().first { it.handle == 12 }
            assertEquals("NEF", target.ext)
            val part = java.io.ByteArrayOutputStream()
            var committed = 0L
            var firstSink = ByteArrayOutputStream()
            newClient(server).use { client ->
                client.connect()
                client.openSession()
                val n = client.getPartialObject(12, 0, 65_536, firstSink)
                assertEquals(65_536L, n)
                committed = n
                part.write(firstSink.toByteArray())
                assertContentEquals(DemoMedia.range(target, 0, 65_536), firstSink.toByteArray())

                server.dropNextPartialAfterBytes = 100_000
                val broken = ByteArrayOutputStream()
                assertFailsWith<IOException> {
                    client.getPartialObject(12, committed, 300_000, broken)
                }
                // The partial fragments that arrived before the drop are intentionally not committed.
                assertTrue(broken.size() <= 100_000)
            }
            // Reconnect to the same camera and resume from the last committed offset.
            newClient(server).use { client ->
                client.connect()
                // Simulate a stale session left by the previous crash: server forces SessionAlreadyOpen once.
                server.sessionAlreadyOpenOnce = true
                client.openSession()
                val buf = ByteArray(1 shl 16)
                while (committed < target.size) {
                    val want = minOf(buf.size.toLong(), target.size - committed).toInt()
                    val sink = ByteArrayOutputStream()
                    val n = client.getPartialObject(12, committed, want, sink)
                    assertTrue(n in 1..want.toLong())
                    part.write(sink.toByteArray())
                    committed += n
                }
            }
            assertTrue(committed == target.size)
            val sha = MessageDigest.getInstance("SHA-256")
            val expectedSha = MessageDigest.getInstance("SHA-256").digest(DemoMedia.range(target, 0, target.size.toInt()))
            val chunked = ByteArray(256 * 1024)
            val actual = part.toByteArray()
            var off = 0
            while (off < actual.size) {
                val n = minOf(chunked.size, actual.size - off)
                sha.update(actual, off, n)
                off += n
            }
            assertContentEquals(expectedSha, sha.digest())
        }
    }

    @Test
    fun strictPartialLimitStillCompletes() {
        DemoPtpServer(initialObjects = 5).use { server ->
            server.start()
            server.strictPartialLimit = true
            val target = server.snapshotObjects().first { it.handle == 12 || it.handle == 5 }
            newClient(server).use { client ->
                client.connect()
                client.openSession()
                val out = ByteArrayOutputStream()
                var off = 0L
                while (off < target.size) {
                    val sink = ByteArrayOutputStream()
                    val n = client.getPartialObject(target.handle, off, 200_000, sink)
                    out.write(sink.toByteArray())
                    off += n
                }
                assertContentEquals(DemoMedia.range(target, 0, target.size.toInt()), out.toByteArray())
            }
        }
    }

    @Test
    fun rejectedInitAndRetry() {
        val otherGuid = ByteArray(16) { 0x42 }
        DemoPtpServer(initialObjects = 2, rejectGuid = otherGuid).use { server ->
            server.start()
            val e = assertFailsWith<PtpIpException> {
                newClient(server).use { it.connect() }
            }
            assertEquals(Ptp.PACKET_INIT_FAIL, e.packetType)
            newClient(server, guid = otherGuid).use { client ->
                client.connect()
                client.openSession()
                assertEquals(2, client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID).size)
            }
        }
    }

    @Test
    fun initFailureIsRetryable() {
        DemoPtpServer(initialObjects = 2).use { server ->
            server.start()
            server.failNextInit = true
            assertFailsWith<PtpIpException> { newClient(server).use { it.connect() } }
            newClient(server).use { client ->
                val ack = client.connect()
                assertTrue(ack.connectionNumber >= 1)
                client.openSession()
                assertEquals(2, client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID).size)
            }
        }
    }

    @Test
    fun deviceBusyIsReportedAndRecoverable() {
        DemoPtpServer(initialObjects = 2).use { server ->
            server.start()
            newClient(server).use { client ->
                client.connect()
                client.openSession()
                server.busyNextCommand = true
                val e = assertFailsWith<PtpException> { client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID) }
                assertEquals(Ptp.RESP_DEVICE_BUSY, e.code)
                assertEquals(2, client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID).size)
            }
        }
    }

    @Test
    fun eventsAndVendorQueueAnnounceNewCapture() {
        DemoPtpServer(initialObjects = 4).use { server ->
            server.start()
            val received = AtomicReference<PtpEvent>()
            val latch = CountDownLatch(1)
            newClient(server, onEvent = { ev ->
                received.set(ev)
                latch.countDown()
            }).use { client ->
                client.connect()
                client.openSession()
                val newHandle = server.simulateCapture()
                assertTrue(latch.await(3, TimeUnit.SECONDS), "camera event not delivered")
                val event = received.get()
                assertNotNull(event)
                assertEquals(Ptp.EVENT_OBJECT_ADDED, event.code)
                assertEquals(listOf(newHandle.toLong()), event.params)

                val queued = client.getNikonEventQueue()
                assertTrue(queued.any { it.code == Ptp.EVENT_OBJECT_ADDED && it.params.firstOrNull() == newHandle.toLong() })
                val handles = client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID)
                assertTrue(newHandle in handles)
                assertEquals(4 + 1, handles.size)
            }
        }
    }

    @Test
    fun eventSocketDropNotifiesListener() {
        DemoPtpServer(initialObjects = 2).use { server ->
            server.start()
            val dropped = CountDownLatch(1)
            newClient(server, onDisconnect = { dropped.countDown() }).use { client ->
                client.connect()
                client.openSession()
                server.forceDisconnectClients()
                assertTrue(dropped.await(3, TimeUnit.SECONDS), "disconnect not reported")
                assertFailsWith<IOException> { client.getObjectHandles(DemoPtpServer.CARD_STORAGE_ID) }
            }
        }
    }
}