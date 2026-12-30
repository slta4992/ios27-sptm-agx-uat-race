//
//  PenumbraMachO.m
//  PenumbraTools tools — Mach-O helpers for the repack pipeline.
//

#import "PenumbraMachO.h"
#import <mach-o/loader.h>
#import <mach-o/fat.h>
#import <mach-o/nlist.h>

static BOOL penumbra_read_header(NSString *path, NSData **outData)
{
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!fh) return NO;
    NSData *head = nil;
    @try { head = [fh readDataOfLength:0x4000]; } @catch (NSException *e) { head = nil; }
    @try { [fh closeFile]; } @catch (NSException *e) {}
    if (head.length < sizeof(struct mach_header_64)) return NO;
    // A big load-command area may extend past the first 16 KiB read.
    const struct mach_header_64 *mh = head.bytes;
    NSUInteger need = sizeof(struct mach_header_64) + mh->sizeofcmds;
    if (need > head.length) {
        NSData *whole = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        if (!whole || whole.length < need) return NO;
        head = whole;
    }
    *outData = head;
    return YES;
}

static BOOL penumbra_is_thin_arm64(NSData *data)
{
    if (data.length < sizeof(struct mach_header_64)) return NO;
    const struct mach_header_64 *mh = data.bytes;
    if (mh->magic != MH_MAGIC_64) return NO;
    return mh->cputype == CPU_TYPE_ARM64;
}

NSArray<NSString *> *PenumbraMachOLoadedDylibs(NSString *binaryPath)
{
    NSMutableArray *out = [NSMutableArray array];
    NSData *data = nil;
    if (!penumbra_read_header(binaryPath, &data) || !penumbra_is_thin_arm64(data)) return out;
    const struct mach_header_64 *mh = data.bytes;
    const uint8_t *base = data.bytes;
    NSUInteger limit = data.length;
    const uint8_t *p = base + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if ((NSUInteger)(p - base) + sizeof(struct load_command) > limit) break;
        const struct load_command *lc = (const struct load_command *)p;
        if (lc->cmdsize < sizeof(struct load_command)) break;
        if (lc->cmd == LC_LOAD_DYLIB || lc->cmd == LC_LOAD_WEAK_DYLIB ||
            lc->cmd == LC_REEXPORT_DYLIB || lc->cmd == (LC_LOAD_DYLIB | LC_REQ_DYLD)) {
            const struct dylib_command *dc = (const struct dylib_command *)p;
            NSUInteger nameOff = dc->dylib.name.offset;
            if (nameOff < lc->cmdsize) {
                const char *name = (const char *)p + nameOff;
                NSUInteger maxLen = lc->cmdsize - nameOff;
                NSString *s = [[NSString alloc] initWithBytes:name length:strnlen(name, maxLen)
                                                      encoding:NSUTF8StringEncoding];
                if (s.length) [out addObject:s];
            }
        }
        p += lc->cmdsize;
    }
    return out;
}

NSUInteger PenumbraMachOHeaderPadding(NSString *binaryPath)
{
    NSData *data = nil;
    if (!penumbra_read_header(binaryPath, &data) || !penumbra_is_thin_arm64(data)) return 0;
    const struct mach_header_64 *mh = data.bytes;
    const uint8_t *base = data.bytes;
    NSUInteger commandsEnd = sizeof(struct mach_header_64) + mh->sizeofcmds;
    NSUInteger limit = data.length;
    const uint8_t *p = base + sizeof(struct mach_header_64);
    NSUInteger firstData = 0;
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        if ((NSUInteger)(p - base) + sizeof(struct load_command) > limit) break;
        const struct load_command *lc = (const struct load_command *)p;
        if (lc->cmdsize < sizeof(struct load_command)) break;
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *sc = (const struct segment_command_64 *)p;
            const struct section_64 *sect = (const struct section_64 *)(p + sizeof(*sc));
            uint32_t nsects = sc->nsects;
            if (sizeof(*sc) + (NSUInteger)nsects * sizeof(*sect) <= lc->cmdsize) {
                for (uint32_t s = 0; s < nsects; s++) {
                    if (sect[s].offset > 0 && (firstData == 0 || sect[s].offset < firstData)) {
                        firstData = sect[s].offset;
                    }
                }
            }
        }
        p += lc->cmdsize;
    }
    if (firstData == 0) return 0;
    return firstData > commandsEnd ? (firstData - commandsEnd) : 0;
}

NSString *PenumbraMachOInjectResultText(PenumbraMachOInjectResult result)
{
    switch (result) {
        case PenumbraMachOInjectOK: return @"ok";
        case PenumbraMachOInjectNotMachO: return @"not a thin 64-bit arm64 Mach-O image";
        case PenumbraMachOInjectBadArgs: return @"missing binary path or load path";
        case PenumbraMachOInjectNoRoom: return @"no header padding left for another load command";
        case PenumbraMachOInjectIOError: return @"read or write failed";
    }
    return @"unknown";
}

PenumbraMachOInjectResult PenumbraMachOAddDylibLoader(NSString *binaryPath, NSString *installName,
                                            NSError **error)
{
    if (binaryPath.length == 0 || installName.length == 0) return PenumbraMachOInjectBadArgs;

    NSData *data = nil;
    if (!penumbra_read_header(binaryPath, &data)) {
        if (error) *error = [NSError errorWithDomain:@"PenumbraMachO" code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"cannot read binary"}];
        return PenumbraMachOInjectIOError;
    }
    if (!penumbra_is_thin_arm64(data)) return PenumbraMachOInjectNotMachO;

    const char *nameUtf8 = installName.UTF8String;
    if (!nameUtf8) return PenumbraMachOInjectBadArgs;
    NSUInteger nameLen = strlen(nameUtf8) + 1;

    // struct dylib_command already contains one byte of the name (name.offset).
    NSUInteger cmdSize = sizeof(struct dylib_command) + nameLen - 1;
    cmdSize = (cmdSize + 7u) & ~(NSUInteger)7u;   // 8-byte aligned on arm64
    if (cmdSize > 0xFFFF) return PenumbraMachOInjectBadArgs;

    NSUInteger padding = PenumbraMachOHeaderPadding(binaryPath);
    if (padding < cmdSize) return PenumbraMachOInjectNoRoom;

    const struct mach_header_64 *mh = data.bytes;
    NSUInteger commandsEnd = sizeof(struct mach_header_64) + mh->sizeofcmds;

    // Build the new load command.
    uint8_t *cmd = calloc(1, cmdSize);
    if (!cmd) return PenumbraMachOInjectIOError;
    struct dylib_command *dc = (struct dylib_command *)cmd;
    dc->cmd = LC_LOAD_DYLIB;
    dc->cmdsize = (uint32_t)cmdSize;
    dc->dylib.name.offset = sizeof(struct dylib_command);
    dc->dylib.timestamp = 1;
    dc->dylib.current_version = 0x10000;
    dc->dylib.compatibility_version = 0x10000;
    memcpy(cmd + sizeof(struct dylib_command), nameUtf8, nameLen);

    // Patch the header fields in memory, then write header+command block back.
    struct mach_header_64 newHeader = *mh;
    newHeader.ncmds = mh->ncmds + 1;
    newHeader.sizeofcmds = mh->sizeofcmds + (uint32_t)cmdSize;

    BOOL ok = NO;
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:binaryPath];
    if (fh) {
        @try {
            [fh seekToFileOffset:0];
            [fh writeData:[NSData dataWithBytes:&newHeader length:sizeof(newHeader)]];
            // The existing load commands are untouched: the new one goes into the
            // padding right after them.
            [fh seekToFileOffset:commandsEnd];
            [fh writeData:[NSData dataWithBytes:cmd length:cmdSize]];
            ok = YES;
        } @catch (NSException *e) {
            ok = NO;
        }
        @try { [fh closeFile]; } @catch (NSException *e) {}
    }
    free(cmd);
    if (!ok) {
        if (error) *error = [NSError errorWithDomain:@"PenumbraMachO" code:2
                                            userInfo:@{NSLocalizedDescriptionKey: @"write failed"}];
        return PenumbraMachOInjectIOError;
    }
    return PenumbraMachOInjectOK;
}
