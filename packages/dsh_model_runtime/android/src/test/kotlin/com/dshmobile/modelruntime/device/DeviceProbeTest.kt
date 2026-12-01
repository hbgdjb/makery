package com.dshmobile.modelruntime.device

import org.junit.Assert.assertEquals
import org.junit.Test

class DeviceProbeTest {
    @Test
    fun `ram tiers match catalog rules`() {
        assertEquals("A" to "入门", DeviceProbe.tierFor(4096))
        assertEquals("A" to "入门", DeviceProbe.tierFor(6143))
        assertEquals("B" to "均衡", DeviceProbe.tierFor(6144))
        assertEquals("B" to "均衡", DeviceProbe.tierFor(8191))
        assertEquals("C" to "高端", DeviceProbe.tierFor(8192))
        assertEquals("C" to "高端", DeviceProbe.tierFor(12287))
        assertEquals("D" to "旗舰", DeviceProbe.tierFor(12288))
        assertEquals("D" to "旗舰", DeviceProbe.tierFor(16384))
    }
}
