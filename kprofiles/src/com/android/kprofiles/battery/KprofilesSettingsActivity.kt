/*
 * SPDX-FileCopyrightText: 2022 CannedShroud
 * SPDX-License-Identifier: Apache-2.0
 */

package com.android.kprofiles.battery

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import androidx.preference.PreferenceCategory
import androidx.preference.SwitchPreferenceCompat
import com.android.kprofiles.KProfiles
import com.android.kprofiles.KProfiles.Mode
import com.android.kprofiles.R
import com.android.settingslib.collapsingtoolbar.CollapsingToolbarBaseActivity
import com.android.settingslib.collapsingtoolbar.R as CollapsingR
import com.android.settingslib.widget.FooterPreference
import com.android.settingslib.widget.SelectorWithWidgetPreference
import com.android.settingslib.widget.SettingsBasePreferenceFragment
import com.android.settingslib.widget.TopIntroPreference

class KprofilesSettingsActivity : CollapsingToolbarBaseActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            supportFragmentManager
                .beginTransaction()
                .replace(CollapsingR.id.content_frame, KProfilesFragment())
                .commit()
        }
    }
}

class KProfilesFragment :
    SettingsBasePreferenceFragment(), SelectorWithWidgetPreference.OnClickListener {

    private val selectors = mutableMapOf<Mode, SelectorWithWidgetPreference>()
    private lateinit var autoSwitch: SwitchPreferenceCompat

    // The QS tile can change the mode while this screen is open.
    private val receiver =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = refresh()
        }

    override fun onCreatePreferences(savedInstanceState: Bundle?, rootKey: String?) {
        val context = requireContext()
        val screen = preferenceManager.createPreferenceScreen(context)
        val supported = KProfiles.isSupported

        screen.addPreference(
            TopIntroPreference(context).apply { title = getString(R.string.kprofiles_summary) }
        )

        val modes =
            PreferenceCategory(context).apply { title = getString(R.string.kprofiles_modes_title) }
        screen.addPreference(modes)
        Mode.entries.forEach { mode ->
            val selector =
                SelectorWithWidgetPreference(context).apply {
                    key = "mode_${mode.value}"
                    isPersistent = false
                    title = getString(mode.title)
                    summary = mode.summary(context)
                    setIcon(mode.icon)
                    isEnabled = supported
                    setOnClickListener(this@KProfilesFragment)
                }
            modes.addPreference(selector)
            selectors[mode] = selector
        }

        autoSwitch =
            SwitchPreferenceCompat(context).apply {
                key = KProfiles.KEY_AUTO
                title = getString(R.string.kprofiles_auto_title)
                summary = getString(R.string.kprofiles_auto_summary)
                isIconSpaceReserved = false
                isEnabled = KProfiles.isAutoSupported
                setOnPreferenceChangeListener { _, value -> KProfiles.setAuto(value as Boolean) }
            }
        screen.addPreference(autoSwitch)

        if (!supported) {
            screen.addPreference(
                FooterPreference(context).apply { title = getString(R.string.kprofiles_not_supported) }
            )
        }

        preferenceScreen = screen
    }

    override fun onStart() {
        super.onStart()
        requireContext()
            .registerReceiver(
                receiver, IntentFilter(KProfiles.ACTION_CHANGED), Context.RECEIVER_NOT_EXPORTED)
        refresh()
    }

    override fun onStop() {
        requireContext().unregisterReceiver(receiver)
        super.onStop()
    }

    override fun onRadioButtonClicked(emitter: SelectorWithWidgetPreference) {
        val mode = selectors.entries.first { it.value == emitter }.key
        if (KProfiles.setMode(requireContext(), mode)) select(mode)
    }

    private fun refresh() {
        if (KProfiles.isSupported) select(KProfiles.readMode())
        if (KProfiles.isAutoSupported) autoSwitch.isChecked = KProfiles.readAuto()
    }

    private fun select(mode: Mode) {
        selectors.forEach { (m, pref) -> pref.isChecked = m == mode }
    }
}
