package com.limelight.preferences;

import static org.junit.Assert.assertEquals;

import android.app.Application;
import android.preference.PreferenceManager;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

/**
 * The Color sliders in Settings under Video: what the Vulkan renderer gets
 * is the number the sliders saved, and a fresh install starts at neutral,
 * 100 for contrast, saturation and gamma. Each test sets the values first,
 * so they don't depend on running order.
 */
@RunWith(RobolectricTestRunner.class)
// PreferenceConfiguration reaches MoonBridge, which loads the native streaming library in its
// static block. Instrumenting it lets Robolectric skip loadLibrary and stub the native calls.
@Config(sdk = 36, instrumentedPackages = {"com.limelight.nvstream.jni"})
public class ColorSettingTest {
    private final Application context = RuntimeEnvironment.getApplication();

    private PreferenceConfiguration readWithColor(Integer contrast, Integer saturation, Integer gamma) {
        if (contrast == null) {
            PreferenceManager.getDefaultSharedPreferences(context).edit()
                    .remove("seekbar_color_contrast").commit();
        }
        else {
            PreferenceManager.getDefaultSharedPreferences(context).edit()
                    .putInt("seekbar_color_contrast", contrast).commit();
        }
        if (saturation == null) {
            PreferenceManager.getDefaultSharedPreferences(context).edit()
                    .remove("seekbar_color_saturation").commit();
        }
        else {
            PreferenceManager.getDefaultSharedPreferences(context).edit()
                    .putInt("seekbar_color_saturation", saturation).commit();
        }
        if (gamma == null) {
            PreferenceManager.getDefaultSharedPreferences(context).edit()
                    .remove("seekbar_color_gamma").commit();
        }
        else {
            PreferenceManager.getDefaultSharedPreferences(context).edit()
                    .putInt("seekbar_color_gamma", gamma).commit();
        }
        return PreferenceConfiguration.readPreferences(context);
    }

    @Test
    public void colorDefaultsToNeutral() {
        PreferenceConfiguration config = readWithColor(null, null, null);
        assertEquals(100, config.colorContrast);
        assertEquals(100, config.colorSaturation);
        assertEquals(100, config.colorGamma);
    }

    @Test
    public void colorReadsTheSavedValues() {
        PreferenceConfiguration config = readWithColor(125, 80, 150);
        assertEquals(125, config.colorContrast);
        assertEquals(80, config.colorSaturation);
        assertEquals(150, config.colorGamma);
    }

    // A value saved some other way can't push the sliders past either end
    @Test
    public void colorClampsOutOfRangeValues() {
        PreferenceConfiguration config = readWithColor(10, 250, 300);
        assertEquals(50, config.colorContrast);
        assertEquals(200, config.colorSaturation);
        assertEquals(200, config.colorGamma);
    }

    // The in-stream sliders save what they set, so the next stream starts with them
    @Test
    public void colorSavesTheLiveValues() {
        PreferenceConfiguration.setColorContrast(context, 120);
        PreferenceConfiguration.setColorSaturation(context, 90);
        PreferenceConfiguration.setColorGamma(context, 130);
        PreferenceConfiguration config = PreferenceConfiguration.readPreferences(context);
        assertEquals(120, config.colorContrast);
        assertEquals(90, config.colorSaturation);
        assertEquals(130, config.colorGamma);
    }

    @Test
    public void colorSaveClampsOutOfRangeValues() {
        PreferenceConfiguration.setColorContrast(context, 10);
        PreferenceConfiguration.setColorSaturation(context, 300);
        PreferenceConfiguration.setColorGamma(context, 20);
        PreferenceConfiguration config = PreferenceConfiguration.readPreferences(context);
        assertEquals(50, config.colorContrast);
        assertEquals(200, config.colorSaturation);
        assertEquals(50, config.colorGamma);
    }

    @Test
    public void colorPercentToFactorIsNeutralAt100() {
        assertEquals(1.0f, PreferenceConfiguration.colorPercentToFactor(100), 0.0f);
        assertEquals(0.5f, PreferenceConfiguration.colorPercentToFactor(50), 0.0f);
        assertEquals(2.0f, PreferenceConfiguration.colorPercentToFactor(200), 0.0f);
    }
}
