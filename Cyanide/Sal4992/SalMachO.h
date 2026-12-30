//
//  SalMachO.h
//  Sal4992 tools — Mach-O helpers for the repack pipeline.
//
//  Only thin arm64 / arm64e images are handled (that is what iOS apps ship).
//  Injection writes an extra LC_LOAD_DYLIB into the header padding that Xcode
//  leaves between the load commands and the first section, so no byte of code
//  moves: the result is a byte-identical image plus one load command.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SalMachOInjectResult) {
    SalMachOInjectOK = 0,
    SalMachOInjectNotMachO,      // not a 64-bit thin image (fat / 32-bit / script)
    SalMachOInjectBadArgs,       // nil path or empty install name
    SalMachOInjectNoRoom,        // header padding too small for the new command
    SalMachOInjectIOError,       // read/write failed
};

/// Every LC_LOAD_DYLIB / LC_LOAD_WEAK_DYLIB / LC_REEXPORT_DYLIB install name.
FOUNDATION_EXPORT NSArray<NSString *> *SalMachOLoadedDylibs(NSString *binaryPath);

/// Bytes left in the header padding of a thin arm64 image (0 for anything else).
FOUNDATION_EXPORT NSUInteger SalMachOHeaderPadding(NSString *binaryPath);

/// Adds `installName` (e.g. "@executable_path/Foo.dylib") as LC_LOAD_DYLIB.
FOUNDATION_EXPORT SalMachOInjectResult SalMachOAddDylibLoader(NSString *binaryPath,
                                                              NSString *installName,
                                                              NSError ** _Nullable error);

/// Human readable reason for a result code.
FOUNDATION_EXPORT NSString *SalMachOInjectResultText(SalMachOInjectResult result);

NS_ASSUME_NONNULL_END
