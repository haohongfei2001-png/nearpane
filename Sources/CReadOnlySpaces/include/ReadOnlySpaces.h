#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGGeometry.h>
#include <stdint.h>
#include "NativeSplitReceiver.h"
#include "AXWindowNumberABI.h"

// The Host, ordinary-window controller and disposable readers share this read-only
// shim. Space symbol/shape reads remain limited to arm64 kern.osversion build
// family 26 and grant no engine write qualification. The AX bridge has its own gate;
// callers retain their independent TCC, process and AX identity checks.
int NPReadOnlySpacesOpen(void);
// Metadata-only inventory on that ABI family, including a runtime shape probe.
int NPProbeReadOnlyCatalog(void);
CFArrayRef _Nullable NPCopyValidatedCatalog(void) CF_RETURNS_RETAINED;
CFArrayRef _Nullable NPReadInventory(void) CF_RETURNS_RETAINED;
// Complete read-only Space numbers, including classic hidden Spaces (selector 15).
// Unlike the managed display roster, this can independently confirm a former
// hidden ID is absent. A null result is unavailable, never an empty inventory.
CFArrayRef _Nullable NPReadAllSpaceNumbers(void) CF_RETURNS_RETAINED;
CFArrayRef _Nullable NPReadWindowSpaces(uint32_t window) CF_RETURNS_RETAINED;
// Physical witnesses include classic hidden Spaces (selector 15). The ordinary
// catalogue above keeps selector 7; neither view changes window membership.
CFArrayRef _Nullable NPReadWindowSpacesIncludingHidden(uint32_t window) CF_RETURNS_RETAINED;

// Raw type of an already witnessed Space. Returns -1 for an unavailable read.
int NPReadCatalogSpaceType(uint64_t space);

// Read-only WindowServer member numbers for one already witnessed Space.
CFArrayRef _Nullable NPReadCatalogSpaceWindowNumbers(uint64_t space) CF_RETURNS_RETAINED;

// Pre-compositor logical rectangle for the read-only roster. No content or action authority.
// Returns zero outside the supported ABI family, for absent symbols or invalid bounds.
int NPReadCatalogLogicalBounds(uint32_t window, CGRect * _Nonnull bounds);

// AX-only private read on arm64 kern.osversion build families 25/26. Its narrow
// symbol attempt is independent of the build-family-26 Space ABI gate above. A positive
// number alone never replaces retained AX equality or the process-birth witness.
uint32_t NPReadAXWindowNumber(CFTypeRef _Nonnull element);

// Exact ID-only query including offscreen records: absent (0), present (1), unavailable (-1).
int NPReadWindowNumberPresence(uint32_t window);

// Anonymous pre-consent numbers only. No window dictionaries, titles or pixels.
int NPReadExistingWindowNumbers(uint32_t * _Nonnull out, int capacity);

// Fresh complete on-screen number list, including desktop elements. Unlike a
// description read, this does not request every visible window's metadata.
// A complete empty list returns 0; unavailable, malformed or truncated is -1.
int NPReadOnscreenWindowNumbers(uint32_t * _Nonnull out, int capacity);

// Background wake-up hint only: hash the ordered visible and all-window IDs.
// Returns 0 on an unreadable list. Never establishes a window identity or authority.
int NPReadWindowNumbersFingerprint(uint64_t * _Nonnull out);

// Return only the supplied visible windows, in their original global z-order.
// An empty array proves none appeared in the on-screen ID list. Missing or
// inconsistent descriptions for IDs present in that list return NULL.
CFArrayRef _Nullable NPReadVisibleWindowDescriptions(const uint32_t * _Nonnull windows, int count) CF_RETURNS_RETAINED;

// One public description request for already observed window numbers, including
// hidden windows. Callers must match each returned number; disappearance can
// produce a partial result and does not establish absence.
CFArrayRef _Nullable NPReadWindowDescriptions(const uint32_t * _Nonnull windows, int count) CF_RETURNS_RETAINED;
