//
//  PenumbraZip.m
//  PenumbraTools tools — ZIP writer/reader built on zlib.
//

#import "PenumbraZip.h"
#import <zlib.h>

static void penumbra_le16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v & 0xFF); p[1] = (uint8_t)(v >> 8); }
static void penumbra_le32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xFF); p[1] = (uint8_t)((v >> 8) & 0xFF);
    p[2] = (uint8_t)((v >> 16) & 0xFF); p[3] = (uint8_t)((v >> 24) & 0xFF);
}
static uint16_t penumbra_rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t penumbra_rd32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static NSError *penumbra_err(NSString *msg)
{
    return [NSError errorWithDomain:@"PenumbraZip" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}];
}

static BOOL penumbra_write(NSFileHandle *fh, const void *buf, NSUInteger len)
{
    if (len == 0) return YES;
    @try {
        [fh writeData:[NSData dataWithBytesNoCopy:(void *)buf length:len freeWhenDone:NO]];
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}

#pragma mark - Writer

static BOOL penumbra_deflate_chunk(z_stream *zs, const uint8_t *in, size_t inLen,
                              uint8_t *out, size_t outCap, size_t *outLen)
{
    zs->next_in = (Bytef *)in;
    zs->avail_in = (uInt)inLen;
    zs->next_out = out;
    zs->avail_out = (uInt)outCap;
    int rc = deflate(zs, Z_NO_FLUSH);
    if (rc != Z_OK && rc != Z_STREAM_END && rc != Z_BUF_ERROR) return NO;
    *outLen = outCap - zs->avail_out;
    return YES;
}

typedef struct {
    uint32_t crc;
    uint32_t csize;
    uint32_t usize;
    uint32_t headerOffset;
    uint16_t method;
} PenumbraZipEntryState;

static BOOL penumbra_write_member(NSFileHandle *fh, NSString *arcName, NSString *pathOnDisk,
                             NSData *inlineData, BOOL compressed, PenumbraZipEntryState *outState,
                             NSError **error)
{
    const char *utf8 = arcName.UTF8String;
    if (!utf8) { if (error) *error = penumbra_err(@"bad member name"); return NO; }
    uint32_t nameLen = (uint32_t)strlen(utf8);
    if (nameLen > 0xFFFF) { if (error) *error = penumbra_err(@"member name too long"); return NO; }

    BOOL isDir = [arcName hasSuffix:@"/"];
    uint64_t hintSize = inlineData ? (uint64_t)inlineData.length : 0;
    if (!inlineData && !isDir) {
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:pathOnDisk error:nil];
        hintSize = [attrs[NSFileSize] unsignedLongLongValue];
    }
    if (hintSize > 0xF0000000ULL) { if (error) *error = penumbra_err(@"file too large for this zip writer"); return NO; }

    uint16_t method = (compressed && !isDir) ? 8 : 0;

    // Local header (padded later).
    uint8_t hdr[30];
    memset(hdr, 0, sizeof(hdr));
    penumbra_le32(hdr + 0, 0x04034b50);
    penumbra_le16(hdr + 4, 20);
    penumbra_le16(hdr + 6, 0x0800);          // UTF-8 names
    penumbra_le16(hdr + 8, method);
    penumbra_le16(hdr + 10, 0);              // time
    penumbra_le16(hdr + 12, 0x21);           // date (1980-01-01)
    penumbra_le16(hdr + 26, (uint16_t)nameLen);
    penumbra_le16(hdr + 28, 0);

    uint32_t headerOffset = (uint32_t)fh.offsetInFile;
    if (!penumbra_write(fh, hdr, sizeof(hdr))) { if (error) *error = penumbra_err(@"write failed"); return NO; }
    if (!penumbra_write(fh, utf8, nameLen)) { if (error) *error = penumbra_err(@"write failed"); return NO; }

    uint32_t crc = (uint32_t)crc32(0, NULL, 0);
    uint64_t usize = 0, csize = 0;

    if (isDir) {
        // nothing to write
    } else if (inlineData) {
        usize = inlineData.length;
        crc = (uint32_t)crc32(crc, inlineData.bytes, (uInt)inlineData.length);
        if (method == 8) {
            z_stream zs; memset(&zs, 0, sizeof(zs));
            if (deflateInit2(&zs, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
                if (error) *error = penumbra_err(@"deflate init failed"); return NO;
            }
            uint8_t out[65536];
            const uint8_t *in = inlineData.bytes; size_t remaining = inlineData.length;
            // feed everything (single-shot is fine for in-memory data)
            zs.next_in = (Bytef *)in; zs.avail_in = (uInt)remaining;
            int rc;
            do {
                zs.next_out = out; zs.avail_out = sizeof(out);
                rc = deflate(&zs, Z_FINISH);
                size_t produced = sizeof(out) - zs.avail_out;
                if (produced && !penumbra_write(fh, out, produced)) { deflateEnd(&zs); if (error) *error = penumbra_err(@"write failed"); return NO; }
                csize += produced;
            } while (rc == Z_OK);
            deflateEnd(&zs);
            if (rc != Z_STREAM_END) { if (error) *error = penumbra_err(@"deflate failed"); return NO; }
        } else {
            if (!penumbra_write(fh, inlineData.bytes, inlineData.length)) { if (error) *error = penumbra_err(@"write failed"); return NO; }
            csize = inlineData.length;
        }
    } else {
        NSFileHandle *src = [NSFileHandle fileHandleForReadingAtPath:pathOnDisk];
        if (!src) { if (error) *error = penumbra_err([NSString stringWithFormat:@"cannot read %@", pathOnDisk]); return NO; }
        z_stream zs; memset(&zs, 0, sizeof(zs));
        BOOL deflating = (method == 8);
        if (deflating && deflateInit2(&zs, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8,
                                      Z_DEFAULT_STRATEGY) != Z_OK) {
            [src closeFile];
            if (error) *error = penumbra_err(@"deflate init failed");
            return NO;
        }
        uint8_t *in = malloc(262144), *out = malloc(262144);
        if (!in || !out) {
            free(in); free(out); if (deflating) deflateEnd(&zs); [src closeFile];
            if (error) *error = penumbra_err(@"out of memory");
            return NO;
        }
        BOOL ok = YES;
        while (YES) {
            @autoreleasepool {
                NSData *chunk = [src readDataOfLength:262144];
                if (chunk.length == 0) break;
                memcpy(in, chunk.bytes, chunk.length);
                usize += chunk.length;
                crc = (uint32_t)crc32(crc, in, (uInt)chunk.length);
                if (!deflating) {
                    if (!penumbra_write(fh, in, chunk.length)) { ok = NO; break; }
                    csize += chunk.length;
                } else {
                    zs.next_in = in; zs.avail_in = (uInt)chunk.length;
                    while (zs.avail_in > 0) {
                        zs.next_out = out; zs.avail_out = 262144;
                        int rc = deflate(&zs, Z_NO_FLUSH);
                        if (rc != Z_OK && rc != Z_STREAM_END) { ok = NO; break; }
                        size_t produced = 262144 - zs.avail_out;
                        if (produced && !penumbra_write(fh, out, produced)) { ok = NO; break; }
                        csize += produced;
                    }
                    if (!ok) break;
                }
            }
        }
        if (ok && deflating) {
            int rc;
            do {
                zs.next_out = out; zs.avail_out = 262144;
                rc = deflate(&zs, Z_FINISH);
                size_t produced = 262144 - zs.avail_out;
                if (produced && !penumbra_write(fh, out, produced)) { ok = NO; break; }
                csize += produced;
            } while (rc == Z_OK);
            if (rc != Z_STREAM_END) ok = NO;
        }
        free(in); free(out);
        if (deflating) deflateEnd(&zs);
        [src closeFile];
        if (!ok) { if (error) *error = penumbra_err(@"write failed while copying"); return NO; }
    }

    if (usize > 0xF0000000ULL || csize > 0xF0000000ULL) {
        if (error) *error = penumbra_err(@"member too large");
        return NO;
    }

    // Patch the local header with the real sizes/crc.
    uint64_t end = fh.offsetInFile;
    uint8_t patch[12];
    penumbra_le32(patch + 0, crc);
    penumbra_le32(patch + 4, (uint32_t)csize);
    penumbra_le32(patch + 8, (uint32_t)usize);
    @try {
        [fh seekToFileOffset:headerOffset + 14];
        [fh writeData:[NSData dataWithBytes:patch length:sizeof(patch)]];
        [fh seekToFileOffset:end];
    } @catch (NSException *e) {
        if (error) *error = penumbra_err(@"patch failed");
        return NO;
    }

    if (outState) {
        outState->crc = crc;
        outState->csize = (uint32_t)csize;
        outState->usize = (uint32_t)usize;
        outState->headerOffset = headerOffset;
        outState->method = method;
    }
    return YES;
}

BOOL PenumbraZipWriteEntries(NSArray<NSDictionary *> *entries, NSString *zipPath,
                        BOOL compressed, NSError **error)
{
    if (!entries) { if (error) *error = penumbra_err(@"no entries"); return NO; }
    [NSFileManager.defaultManager removeItemAtPath:zipPath error:nil];
    if (![NSFileManager.defaultManager createFileAtPath:zipPath contents:nil attributes:nil]) {
        if (error) *error = penumbra_err(@"cannot create archive");
        return NO;
    }
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:zipPath];
    if (!fh) { if (error) *error = penumbra_err(@"cannot open archive"); return NO; }

    NSMutableData *cd = [NSMutableData data];
    uint32_t count = 0;

    for (NSDictionary *e in entries) {
        NSString *name = e[@"name"];
        if (![name isKindOfClass:NSString.class] || name.length == 0) continue;
        NSString *path = e[@"path"];
        NSData *data = e[@"data"];
        PenumbraZipEntryState st; memset(&st, 0, sizeof(st));
        if (!penumbra_write_member(fh, name, path, data, compressed, &st, error)) {
            @try { [fh closeFile]; } @catch (NSException *x) {}
            return NO;
        }

        const char *utf8 = name.UTF8String;
        uint32_t nameLen = (uint32_t)strlen(utf8);
        uint8_t rec[46];
        memset(rec, 0, sizeof(rec));
        penumbra_le32(rec + 0, 0x02014b50);
        penumbra_le16(rec + 4, 0x031E);
        penumbra_le16(rec + 6, 20);
        penumbra_le16(rec + 8, 0x0800);
        penumbra_le16(rec + 10, st.method);
        penumbra_le16(rec + 12, 0);
        penumbra_le16(rec + 14, 0x21);
        penumbra_le32(rec + 16, st.crc);
        penumbra_le32(rec + 20, st.csize);
        penumbra_le32(rec + 24, st.usize);
        penumbra_le16(rec + 28, (uint16_t)nameLen);
        penumbra_le32(rec + 42, st.headerOffset);
        [cd appendBytes:rec length:sizeof(rec)];
        [cd appendBytes:utf8 length:nameLen];
        count++;
    }

    uint32_t cdOffset = (uint32_t)fh.offsetInFile;
    if (!penumbra_write(fh, cd.bytes, cd.length)) {
        @try { [fh closeFile]; } @catch (NSException *x) {}
        if (error) *error = penumbra_err(@"write failed");
        return NO;
    }
    uint8_t eocd[22];
    memset(eocd, 0, sizeof(eocd));
    penumbra_le32(eocd + 0, 0x06054b50);
    penumbra_le16(eocd + 8, (uint16_t)count);
    penumbra_le16(eocd + 10, (uint16_t)count);
    penumbra_le32(eocd + 12, (uint32_t)cd.length);
    penumbra_le32(eocd + 16, cdOffset);
    BOOL ok = penumbra_write(fh, eocd, sizeof(eocd));
    @try { [fh closeFile]; } @catch (NSException *x) {}
    if (!ok) {
        if (error) *error = penumbra_err(@"write failed");
        return NO;
    }
    return YES;
}

BOOL PenumbraZipWriteDirectory(NSString *dirPath, NSString *zipPath, BOOL compressed, NSError **error)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:dirPath isDirectory:&isDir] || !isDir) {
        if (error) *error = penumbra_err(@"not a directory");
        return NO;
    }
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSString *root = [dirPath hasSuffix:@"/"] ? dirPath : [dirPath stringByAppendingString:@"/"];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:root];
    for (NSString *rel in en) {
        NSString *full = [root stringByAppendingPathComponent:rel];
        BOOL d = NO;
        if (![fm fileExistsAtPath:full isDirectory:&d]) continue;
        if ([rel.lastPathComponent isEqualToString:@".DS_Store"]) continue;
        if (d) {
            [entries addObject:@{@"name": [rel stringByAppendingString:@"/"]}];
        } else {
            [entries addObject:@{@"name": rel, @"path": full}];
        }
    }
    return PenumbraZipWriteEntries(entries, zipPath, compressed, error);
}

#pragma mark - Reader

BOOL PenumbraZipExtract(NSString *zipPath, NSString *destination, NSError **error)
{
    NSData *zip = [NSData dataWithContentsOfFile:zipPath
                                         options:NSDataReadingMappedIfSafe error:error];
    if (!zip) return NO;
    if (zip.length < 22) { if (error) *error = penumbra_err(@"not a zip"); return NO; }

    const uint8_t *bytes = zip.bytes;
    // Locate the end-of-central-directory record (max 64 KiB comment).
    NSUInteger searchFrom = zip.length > (22 + 65535) ? zip.length - (22 + 65535) : 0;
    NSInteger eocd = -1;
    for (NSInteger i = (NSInteger)zip.length - 22; i >= (NSInteger)searchFrom; i--) {
        if (penumbra_rd32(bytes + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) { if (error) *error = penumbra_err(@"no end-of-central-directory"); return NO; }

    uint32_t total = penumbra_rd16(bytes + eocd + 10);
    uint32_t cdOffset = penumbra_rd32(bytes + eocd + 16);
    if (cdOffset >= zip.length) { if (error) *error = penumbra_err(@"bad central directory offset"); return NO; }

    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:error]) return NO;

    NSUInteger p = cdOffset;
    for (uint32_t idx = 0; idx < total; idx++) {
        if (p + 46 > zip.length) break;
        if (penumbra_rd32(bytes + p) != 0x02014b50) break;
        uint16_t method = penumbra_rd16(bytes + p + 10);
        uint32_t csize = penumbra_rd32(bytes + p + 20);
        uint32_t usize = penumbra_rd32(bytes + p + 24);
        uint16_t nameLen = penumbra_rd16(bytes + p + 28);
        uint16_t extraLen = penumbra_rd16(bytes + p + 30);
        uint16_t commentLen = penumbra_rd16(bytes + p + 32);
        uint32_t localOff = penumbra_rd32(bytes + p + 42);
        if (p + 46 + nameLen > zip.length) break;
        NSString *name = [[NSString alloc] initWithBytes:bytes + p + 46
                                                  length:nameLen
                                                encoding:NSUTF8StringEncoding];
        p += 46 + nameLen + extraLen + commentLen;
        if (!name.length) continue;
        if ([name containsString:@".."] || [name hasPrefix:@"/"]) continue;   // no traversal

        NSString *outPath = [destination stringByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtPath:outPath withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }
        if (localOff + 30 > zip.length) continue;
        if (penumbra_rd32(bytes + localOff) != 0x04034b50) continue;
        uint16_t lNameLen = penumbra_rd16(bytes + localOff + 26);
        uint16_t lExtraLen = penumbra_rd16(bytes + localOff + 28);
        NSUInteger dataStart = localOff + 30 + lNameLen + lExtraLen;
        if (dataStart + csize > zip.length) continue;
        [fm createDirectoryAtPath:[outPath stringByDeletingLastPathComponent]
       withIntermediateDirectories:YES attributes:nil error:nil];

        if (method == 0) {
            NSData *payload = [zip subdataWithRange:NSMakeRange(dataStart, csize)];
            [payload writeToFile:outPath atomically:NO];
        } else if (method == 8) {
            NSMutableData *out = [NSMutableData dataWithLength:usize ? usize : 1];
            z_stream zs; memset(&zs, 0, sizeof(zs));
            if (inflateInit2(&zs, -15) != Z_OK) continue;
            zs.next_in = (Bytef *)(bytes + dataStart);
            zs.avail_in = csize;
            zs.next_out = out.mutableBytes;
            zs.avail_out = (uInt)out.length;
            int rc = inflate(&zs, Z_FINISH);
            uInt produced = (uInt)out.length - zs.avail_out;
            inflateEnd(&zs);
            if (rc != Z_STREAM_END && produced == 0) continue;
            [out setLength:produced];
            [out writeToFile:outPath atomically:NO];
        }
    }
    return YES;
}
