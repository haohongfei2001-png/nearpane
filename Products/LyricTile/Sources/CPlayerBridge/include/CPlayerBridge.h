#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// PID-directed Apple Events only. Never launches or activates an application.
/// Each response is bounded JSON. Errors are returned in { errorCode, error }.
/// expectedStart must be the nonzero kernel birth of the selected native instance.
FOUNDATION_EXPORT NSData *LTPReadPlayer(int32_t pid, uint64_t expectedStart, BOOL spotify, BOOL includeArtwork);
/// accepted=true means delivery only; Swift must verify the resulting player state.
FOUNDATION_EXPORT NSData *LTPCommandPlayer(int32_t pid, uint64_t expectedStart, BOOL spotify, NSString *command, double positionSeconds);
/// One explicit pause after an unintended seek resume. Rechecks the exact track
/// ID and kernel birth inside the serial bridge operation; never toggles playback.
FOUNDATION_EXPORT NSData *LTPPausePlayerIfCurrentTrack(int32_t pid, uint64_t expectedStart, BOOL spotify,
    NSString *expectedTrackID, BOOL (^claimDispatch)(void));
FOUNDATION_EXPORT void LTPReleasePlayers(void);
/// Kernel process start time; zero means identity could not be established.
FOUNDATION_EXPORT uint64_t LTPProcessStartMicros(int32_t pid);
FOUNDATION_EXPORT NSString *LTPSystemBuild(void);
/// Explicit user action only; call off the main thread. Never launches a player.
FOUNDATION_EXPORT int32_t LTPAuthorizePlayer(BOOL spotify);
/// Opt-in, bounded diagnostics containing only control stages and process identity.
/// Disabled unless NEARPANE_TRANSPORT_DIAGNOSTICS=1; never records media metadata.
FOUNDATION_EXPORT void LTPRecordTransportDiagnostic(NSString *phase, int32_t pid,
    uint64_t expectedStart, uint64_t observedStart, int32_t status);
NS_ASSUME_NONNULL_END
