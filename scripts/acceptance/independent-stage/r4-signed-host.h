// Shared by the external AX client and the read-only display observer in the reviewed fixture kit.
#pragma once
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
#import <libproc.h>
#import <stdlib.h>
#import <limits.h>
#import <string.h>

static inline NSData *NPPrivateCohortFile(NSString *path, size_t limit) {
    int fd = open(path.fileSystemRepresentation, O_NOFOLLOW | O_CLOEXEC | O_RDONLY | O_NONBLOCK);
    if (fd < 0) return nil;
    struct stat file = {0};
    NSData *result = nil;
    if (fstat(fd, &file) == 0 && S_ISREG(file.st_mode) && file.st_uid == getuid() &&
        (file.st_mode & 0777) == 0600 && file.st_nlink == 1 && file.st_size > 0 && (uint64_t)file.st_size <= limit) {
        NSMutableData *bytes = [NSMutableData dataWithLength:(NSUInteger)file.st_size];
        size_t count = 0;
        while (count < bytes.length) {
            ssize_t n = read(fd, (char *)bytes.mutableBytes + count, bytes.length - count);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;
            count += (size_t)n;
        }
        char extra;
        if (count == bytes.length && read(fd, &extra, 1) == 0) result = bytes;
    }
    close(fd);
    return result;
}

static inline NSString *NPCohortHex(NSData *bytes) {
    NSMutableString *text = [NSMutableString stringWithCapacity:bytes.length * 2];
    for (NSUInteger i = 0; i < bytes.length; i++)
        [text appendFormat:@"%02x", ((const unsigned char *)bytes.bytes)[i]];
    return text;
}

static inline BOOL NPVerifyR4GrantSignature(NSData *der, NSData *bytes, NSData *signature) {
    // SecKey accepts the uncompressed X9.63 point. Require the complete id-ecPublicKey +
    // prime256v1 SubjectPublicKeyInfo prefix used by P256.Signing.PublicKey.derRepresentation.
    const unsigned char p256[] = {0x30,0x59,0x30,0x13,0x06,0x07,0x2a,0x86,0x48,0xce,0x3d,0x02,0x01,0x06,
                                  0x08,0x2a,0x86,0x48,0xce,0x3d,0x03,0x01,0x07,0x03,0x42,0x00,0x04};
    if (!bytes.length || !signature.length || der.length != sizeof(p256) + 64 || memcmp(der.bytes, p256, sizeof(p256)) != 0) return NO;
    NSData *point = [der subdataWithRange:NSMakeRange(sizeof(p256) - 1, 65)];
    NSDictionary *parameters = @{(__bridge NSString *)kSecAttrKeyType:(__bridge NSString *)kSecAttrKeyTypeECSECPrimeRandom,
                                 (__bridge NSString *)kSecAttrKeyClass:(__bridge NSString *)kSecAttrKeyClassPublic};
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)point, (__bridge CFDictionaryRef)parameters, NULL);
    if (!key) return NO;
    BOOL valid = SecKeyVerifySignature(key, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                      (__bridge CFDataRef)bytes, (__bridge CFDataRef)signature, NULL);
    CFRelease(key);
    return valid;
}

// Read the real process image; an installation directory is not an identity.
// This check alone grants no input or capture: those still require the signed cohort below.
static inline NSBundle *NPVerifiedR4HostImage(pid_t pid, NSData **digest) {
    if (digest) *digest = nil;
    char actual[PROC_PIDPATHINFO_MAXSIZE] = {0}, resolved[PATH_MAX] = {0};
    if (pid <= 1 || proc_pidpath(pid, actual, sizeof(actual)) <= 0 || !realpath(actual, resolved)) return nil;
    NSString *executable = @(resolved);
    NSString *appPath = executable.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    if (![appPath.pathExtension.lowercaseString isEqual:@"app"] ||
        ![executable isEqual:[appPath stringByAppendingPathComponent:@"Contents/MacOS/NearpaneHost"]]) return nil;
    NSBundle *bundle = [NSBundle bundleWithPath:appPath];
    char declared[PATH_MAX] = {0};
    if (![bundle.bundleIdentifier isEqual:@"com.holdsnow.nearpane.alpha"] || !bundle.executablePath ||
        !realpath(bundle.executablePath.fileSystemRepresentation, declared) || ![executable isEqual:@(declared)]) return nil;
    SecRequirementRef requirement = NULL;
    SecCodeRef live = NULL;
    SecStaticCodeRef staticCode = NULL;
    CFDictionaryRef signing = NULL;
    CFStringRef rule = CFSTR("anchor apple generic and identifier \"com.holdsnow.nearpane.alpha\" and certificate leaf[subject.OU] = \"ZB9D4T66QB\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists");
    OSStatus status = SecRequirementCreateWithString(rule, kSecCSDefaultFlags, &requirement);
    NSDictionary *attrs = @{(__bridge NSString *)kSecGuestAttributePid: @(pid)};
    if (status == errSecSuccess) status = SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)attrs, 0, &live);
    if (status == errSecSuccess) status = SecCodeCheckValidity(live, kSecCSStrictValidate, requirement);
    if (status == errSecSuccess) status = SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:appPath], 0, &staticCode);
    if (status == errSecSuccess) status = SecStaticCodeCheckValidity(staticCode, kSecCSStrictValidate, requirement);
    if (status == errSecSuccess) status = SecCodeCopySigningInformation(live, kSecCSSigningInformation, &signing);
    NSDictionary *info = CFBridgingRelease(signing);
    if (live) CFRelease(live);
    if (staticCode) CFRelease(staticCode);
    if (requirement) CFRelease(requirement);
    NSData *cdhash = info[(__bridge NSString *)kSecCodeInfoUnique];
    char current[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (status != errSecSuccess || ![cdhash isKindOfClass:NSData.class] || cdhash.length != 20 ||
        proc_pidpath(pid,current,sizeof(current)) <= 0 || strcmp(actual,current)) return nil;
    if (digest) *digest = cdhash;
    return bundle;
}

// The caller independently checks the live PID generation. A consumed JSON receipt alone
// grants no AX input or capture. Verify the signature with the key sealed by this exact Host.
static inline BOOL NPVerifiedR4HostDetails(pid_t pid, uint64_t birth, NSString *phase, NSString *nonce, NSDictionary **verified) {
    if (verified) *verified = nil;
    char resolved[PATH_MAX] = {0};
    if (birth == 0 || !realpath(phase.fileSystemRepresentation, resolved)) return NO;
    phase = @(resolved);
    NSData *cdhash = nil;
    NSBundle *bundle = NPVerifiedR4HostImage(pid,&cdhash);
    NSDictionary *pin = bundle.infoDictionary[@"NearpaneR4QualificationPin"];
    if (!bundle || ![pin isKindOfClass:NSDictionary.class] || ![pin[@"publicKeyDER"] isKindOfClass:NSString.class]) return NO;
    NSData *bytes = NPPrivateCohortFile([phase stringByAppendingPathComponent:@"r4-cohort-consumed.json"], 16384);
    NSData *config = NPPrivateCohortFile([phase stringByAppendingPathComponent:@"config.json"], 262144);
    NSData *signature = NPPrivateCohortFile([phase stringByAppendingPathComponent:@"r4-cohort-signature.der"], 128);
    if (!bytes || !config || !signature) return NO;
    NSDictionary *r = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL];
    if (![r isKindOfClass:NSDictionary.class] || ![r[@"purpose"] isEqual:@"nearpane.r4.signed-product-cohort.v1"] ||
        ![r[@"nonce"] isKindOfClass:NSString.class] || ![r[@"challenge"] isKindOfClass:NSString.class] ||
        ![r[@"evidenceID"] isKindOfClass:NSString.class] || ![pin[@"evidenceID"] isKindOfClass:NSString.class]) return NO;
    NSUUID *n = [[NSUUID alloc] initWithUUIDString:nonce], *challenge = [[NSUUID alloc] initWithUUIDString:r[@"challenge"]];
    NSString *expected = [[@"/private/tmp/nearpane-r4-product." stringByAppendingString:n.UUIDString.lowercaseString ?: @""]
        stringByAppendingPathComponent:[@"host." stringByAppendingString:challenge.UUIDString.lowercaseString ?: @""]];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(config.bytes, (CC_LONG)config.length, hash);
    if (!n || !challenge || ![phase isEqual:expected] || ![r[@"nonce"] isEqual:n.UUIDString] ||
        ![r[@"hostPID"] isEqual:@(pid)] || ![r[@"hostBirth"] isEqual:@(birth)] ||
        ![r[@"hostCDHash"] isEqual:NPCohortHex(cdhash)] ||
        ![r[@"configurationSHA256"] isEqual:NPCohortHex([NSData dataWithBytes:hash length:sizeof(hash)])] ||
        ![r[@"sourceRevision"] isEqual:bundle.infoDictionary[@"NearpaneSourceRevision"]] ||
        ![r[@"workerSHA256"] isEqual:bundle.infoDictionary[@"NearpaneSpacesEngineSHA256"]] ||
        [r[@"evidenceID"] caseInsensitiveCompare:pin[@"evidenceID"]] != NSOrderedSame) return NO;
    NSData *der = [[NSData alloc] initWithBase64EncodedString:pin[@"publicKeyDER"] options:0];
    if (!NPVerifyR4GrantSignature(der, bytes, signature)) return NO;
    if (verified) *verified = r;
    return YES;
}

static inline BOOL NPVerifiedR4Host(pid_t pid, uint64_t birth, NSString *phase, NSString *nonce) {
    return NPVerifiedR4HostDetails(pid, birth, phase, nonce, NULL);
}
