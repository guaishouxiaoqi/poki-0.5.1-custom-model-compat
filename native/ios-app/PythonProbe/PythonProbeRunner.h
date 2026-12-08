#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PythonProbeRunner : NSObject
/// Runs only the fixed script compiled into the application bundle.
+ (NSString *)runBundledProbe;
@end

NS_ASSUME_NONNULL_END
