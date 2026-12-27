/**
 * lv_conf.h for the Call Display (LVGL 9.x)
 *
 * WHERE THIS GOES: in your Arduino "libraries" folder, next to the lvgl folder:
 *     Documents/Arduino/libraries/lv_conf.h
 *     Documents/Arduino/libraries/lvgl/...
 * (Not inside the sketch folder — LVGL won't find it there.)
 *
 * Anything not set here uses LVGL's defaults.
 */
#if 1 /* enable content */
#ifndef LV_CONF_H
#define LV_CONF_H

#define LV_COLOR_DEPTH 16              /* RGB565, matches the GC9A01 */
#define LV_MEM_SIZE (48U * 1024U)      /* LVGL's own heap for widgets */
#define LV_USE_OS LV_OS_NONE           /* LVGL only runs from loop() */
#define LV_DEF_REFR_PERIOD 20          /* ms; smooth pulse animation */

/* Fonts used by the screens (built-in Montserrat, include ° symbol) */
#define LV_FONT_MONTSERRAT_14 1
#define LV_FONT_MONTSERRAT_20 1
#define LV_FONT_MONTSERRAT_28 1
#define LV_FONT_MONTSERRAT_48 1
#define LV_FONT_DEFAULT &lv_font_montserrat_14

/* Widgets the screens don't use are switched off to save flash (Zigbee
 * builds only get 1.25 MB for the app). Flip any back to 1 if you need it.
 * Used: label, arc (plus plain objects). */
#define LV_USE_ANIMIMAGE   0
#define LV_USE_BUTTONMATRIX 0
#define LV_USE_CALENDAR    0
#define LV_USE_CANVAS      0
#define LV_USE_CHART       0
#define LV_USE_CHECKBOX    0
#define LV_USE_DROPDOWN    0
#define LV_USE_IMAGEBUTTON 0
#define LV_USE_KEYBOARD    0
#define LV_USE_LED         0
#define LV_USE_LIST        0
#define LV_USE_MENU        0
#define LV_USE_MSGBOX      0
#define LV_USE_ROLLER      0
#define LV_USE_SCALE       0
#define LV_USE_SLIDER      0
#define LV_USE_SPAN        0
#define LV_USE_SPINBOX     0
#define LV_USE_SPINNER     0
#define LV_USE_SWITCH      0
#define LV_USE_TABLE       0
#define LV_USE_TABVIEW     0
#define LV_USE_TEXTAREA    0
#define LV_USE_TILEVIEW    0
#define LV_USE_WIN         0

#define LV_BUILD_EXAMPLES 0
#define LV_BUILD_DEMOS 0

#endif /* LV_CONF_H */
#endif
