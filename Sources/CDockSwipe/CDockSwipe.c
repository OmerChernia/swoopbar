// Adapted from InstantSpaceSwitcher, Copyright (c) 2026 jurplel, MIT License. See THIRD-PARTY.md.
// Only the macOS 27 form of the event is kept.
#include "CDockSwipe.h"
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>

#pragma pack(push, 1)
typedef struct { uint32_t size, type, options; uint8_t depth, reserved[3]; } EventBase;
typedef struct {
    EventBase base;
    int32_t x, y, z;
    uint32_t swipe_mask;
    uint16_t motion, flavor;
    int32_t progress;
} FluidGesture;
typedef struct { EventBase base; int32_t x, y, z; } Velocity;
typedef struct { uint64_t timestamp, sender; uint32_t options, attribute_length, event_count; } QueueHeader;
typedef struct { QueueHeader header; FluidGesture fluid; Velocity velocity; } Payload;
#pragma pack(pop)
_Static_assert(sizeof(EventBase) == 16 && sizeof(FluidGesture) == 40 && sizeof(Velocity) == 28 && sizeof(QueueHeader) == 28, "layout");

static const double kProgress = 0.000016;    // the smallest 16.16 value: nothing to animate
static const double kFling = 9999.0;         // on the ended phase this commits the switch
static const int kEnded = 4;

static int32_t fixed1616(double v) {
    int32_t f = (int32_t)(v * 65536.0);
    return f == 0 && v != 0.0 ? (v > 0.0 ? 1 : -1) : f;
}

static CGEventRef augmented(CGEventRef event, int phase, int sign) {
    CFDataRef data = CGEventCreateData(kCFAllocatorDefault, event);
    if (!data) return NULL;
    const uint8_t *bytes = CFDataGetBytePtr(data);
    CFIndex length = CFDataGetLength(data);
    static const uint8_t version2[4] = {0, 0, 0, 2};
    if (length < 4 || memcmp(bytes, version2, 4) != 0) { CFRelease(data); return NULL; }

    Payload p;
    memset(&p, 0, sizeof p);
    p.header.timestamp = CGEventGetTimestamp(event);
    if (p.header.timestamp == 0) p.header.timestamp = mach_absolute_time();
    p.header.event_count = phase == kEnded ? 2 : 1;
    p.fluid.base.size = sizeof(FluidGesture);
    p.fluid.base.type = 23;                                   // fluid touch gesture
    p.fluid.base.options = (uint32_t)(phase & 0xFF) << 24;
    p.fluid.x = fixed1616(0.1);
    p.fluid.motion = 1;                                       // horizontal
    p.fluid.flavor = 3;                                       // Dock
    p.fluid.progress = fixed1616(sign * kProgress);
    p.velocity.base.size = sizeof(Velocity);
    p.velocity.base.type = 9;
    p.velocity.base.depth = 1;
    p.velocity.x = fixed1616(sign * kFling);
    size_t size = phase == kEnded ? sizeof p : sizeof p - sizeof(Velocity);

    CFMutableDataRef out = CFDataCreateMutableCopy(kCFAllocatorDefault, 0, data);
    CFRelease(data);
    if (!out) return NULL;
    const uint8_t tag[4] = {(uint8_t)(size >> 8), (uint8_t)size, 4205 >> 8, 4205 & 0xFF};
    CFDataAppendBytes(out, tag, 4);
    CFDataAppendBytes(out, (const uint8_t *)&p, (CFIndex)size);
    CGEventRef result = CGEventCreateFromData(kCFAllocatorDefault, out);
    CFRelease(out);
    return result;
}

CGEventRef ws_create_dock_swipe(int phase, int sign) {
    CGEventRef e = CGEventCreate(NULL);
    if (!e) return NULL;
    CGEventSetIntegerValueField(e, (CGEventField)55, 30);           // type: Dock control
    CGEventSetIntegerValueField(e, (CGEventField)110, 23);          // HID type: Dock swipe
    CGEventSetIntegerValueField(e, (CGEventField)132, phase);
    CGEventSetIntegerValueField(e, (CGEventField)134, phase);
    CGEventSetIntegerValueField(e, (CGEventField)123, 1);           // horizontal
    CGEventSetDoubleValueField(e, (CGEventField)124, sign * kProgress);
    CGEventSetDoubleValueField(e, (CGEventField)138, 3.0);
    CGEventSetDoubleValueField(e, (CGEventField)169, (double)mach_absolute_time());
    CGEventSetDoubleValueField(e, (CGEventField)125, 0.1);
    if (phase == kEnded) CGEventSetDoubleValueField(e, (CGEventField)129, sign * kFling);
    CGEventRef result = augmented(e, phase, sign);
    CFRelease(e);
    return result;
}

bool ws_post_dock_swipe(int sign) {
    const int phases[3] = {1, 2, kEnded};
    CGEventRef events[6] = {0};
    bool ok = true;
    for (int i = 0; i < 3; i++) {
        events[2 * i] = ws_create_dock_swipe(phases[i], sign);
        CGEventRef companion = CGEventCreate(NULL);                  // the Dock ignores a swipe without one
        if (companion) CGEventSetIntegerValueField(companion, (CGEventField)55, 29);
        events[2 * i + 1] = companion;
        ok = ok && events[2 * i] && companion;
    }
    for (int i = 0; i < 6; i++) {
        if (!events[i]) continue;
        if (ok) CGEventPost(kCGSessionEventTap, events[i]);
        CFRelease(events[i]);
    }
    return ok;
}
