#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString * _Nonnull (^PythonProbeHostCall)(NSString *name, NSString *argumentsJSON);

@interface PythonProbeRunner : NSObject
/// The editable example script bundled with the isolated Python-probe build.
+ (NSString *)bundledProbeScript;
/// Whether this app process has already initialized the one-shot interpreter.
+ (BOOL)hasRun;
/// Runs one caller-provided script in the isolated POC runtime. Only `look` and `do` are exposed.
+ (NSString *)runScript:(NSString *)source hostCall:(PythonProbeHostCall)hostCall;
@end

NS_ASSUME_NONNULL_END
