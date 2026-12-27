// Fonts and icons used by the screens
#pragma once
#include <lvgl.h>

#ifdef __cplusplus
extern "C" {
#endif

// Inter (see Inter-OFL.txt), made with lv_font_conv. The command is at the top
// of each file. All have the basic characters plus the degree sign, except
// inter_24_digits, which has only equal-width digits and a colon, for the timer.
LV_FONT_DECLARE(inter_14)
LV_FONT_DECLARE(inter_20)
LV_FONT_DECLARE(inter_24_digits)
LV_FONT_DECLARE(inter_52)

LV_IMAGE_DECLARE(icon_ball_40);
LV_IMAGE_DECLARE(icon_ball_46);
LV_IMAGE_DECLARE(icon_moon_48);
LV_IMAGE_DECLARE(icon_cup_48);

#ifdef __cplusplus
}
#endif
