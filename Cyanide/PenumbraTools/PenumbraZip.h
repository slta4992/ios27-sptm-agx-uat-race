//
//  PenumbraZip.h
//  PenumbraTools tools — self-contained ZIP writer/reader (no zip64, no external libs
//  beyond zlib, which the app already links).
//
//  Used by the IPA repack pipeline and by the container backup/restore tool so
//  the app never has to shell out to `zip`, `ditto` or `tar`.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Recursively zips `dirPath` (stored paths are relative to it).
/// `compressed` = NO stores the files (faster, bigger).
FOUNDATION_EXPORT BOOL PenumbraZipWriteDirectory(NSString *dirPath,
                                            NSString *zipPath,
                                            BOOL compressed,
                                            NSError ** _Nullable error);

/// entries: array of NSDictionary with either
///   @"name" (NSString, path inside the archive) and @"path" (file on disk), or
///   @"name" and @"data" (NSData). Directories: name ends with "/" and no data.
FOUNDATION_EXPORT BOOL PenumbraZipWriteEntries(NSArray<NSDictionary *> *entries,
                                          NSString *zipPath,
                                          BOOL compressed,
                                          NSError ** _Nullable error);

/// Extracts a zip (stored or deflated members) into `destination`.
/// Refuses path traversal ("..", absolute members).
FOUNDATION_EXPORT BOOL PenumbraZipExtract(NSString *zipPath,
                                     NSString *destination,
                                     NSError ** _Nullable error);

NS_ASSUME_NONNULL_END
