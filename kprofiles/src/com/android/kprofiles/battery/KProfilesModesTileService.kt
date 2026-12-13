/*
 * SPDX-FileCopyrightText: 2022 CannedShroud
 * SPDX-License-Identifier: Apache-2.0
 */

package com.android.kprofiles.battery

import android.graphics.drawable.Icon
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.android.kprofiles.KProfiles
import com.android.kprofiles.KProfiles.Mode

class KProfilesModesTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        update(KProfiles.readMode())
    }

    override fun onClick() {
        super.onClick()
        if (!KProfiles.isSupported) return
        val mode = KProfiles.readMode().next
        if (KProfiles.setMode(this, mode)) update(mode)
    }

    private fun update(mode: Mode) {
        val tile = qsTile ?: return
        if (!KProfiles.isSupported) {
            tile.state = Tile.STATE_UNAVAILABLE
        } else {
            val title = getString(mode.title)
            tile.state = if (mode == Mode.NONE) Tile.STATE_INACTIVE else Tile.STATE_ACTIVE
            tile.subtitle = title
            tile.contentDescription = title
            tile.icon = Icon.createWithResource(this, mode.icon)
        }
        tile.updateTile()
    }
}
