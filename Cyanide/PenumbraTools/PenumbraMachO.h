//
//  PenumbraMachO.h
//  PenumbraTools tools — Mach-O helpers for the repack pipeline.
//
//  Only thin arm64 / arm64e images are handled (that is what iOS apps ship).
//  Injection writes an extra LC_LOAD_DYLIB into the header padding that Xcode
//  leaves between the load commands and the first section, so no byte of code
//  moves: the result is a byte-identical image plus one load command.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PenumbraMachOInjectResult) {
    PenumbraMachOInjectOK = 0,
    PenumbraMachOInjectNotMachO,      // not a 64-bit thin image (fat / 32-bit / script)
    PenumbraMachOInjectBadArgs,       // nil path or empty install name
    PenumbraMachOInjectNoRoom,        // header padding too small for the new command
    PenumbraMachOInjectIOError,       // read/write failed
};

/// Every LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB / LC_REEXPORT_DYLIB install name.
FOUNDATION_EXPORT NSArray<NSString *> *PenumbraMachOLoadedDylibs(NSString *binaryPath);

/// Bytes left in the header padding of a thin arm64 image (0 for anything else).
FOUNDATION_EXPORT NSUInteger PenumbraMachOHeaderPadding(NSString *binaryPath);

/// Adds `installName` (e.g. "@executable_path/Foo.dylib") as LC_LOAD_DYLIB.
FOUNDATION_EXPORT PenumbraMachOInjectResult PenumbraMachOAddDylibLoader(NSString *binaryPath,
                                                              NSString *installName,
                                                              NSError ** _Nullable error);

/// Human readable reason for a result code.
FOUNDATION_EXPORT NSString *PenumbraMachOInjectResultText(PenumbraMachOInjectResult result);

NS_ASSUME_NONNULL_END
