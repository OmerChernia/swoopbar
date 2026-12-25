#pragma once
#include <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>

/// Builds one phase (1 began, 2 changed, 4 ended) of a Dock swipe. `sign` is +1 or -1.
/// Returns NULL if this macOS serializes events in an unknown way. The caller releases it.
CGEventRef _Nullable ws_create_dock_swipe(int phase, int sign) CF_RETURNS_RETAINED;

/// Posts one whole swipe, which moves exactly one Space without an animation.
/// All events are built before the first is posted, so a failure posts nothing.
bool ws_post_dock_swipe(int sign);
