#import <Foundation/Foundation.h>
@interface CHNativeStockfish : NSObject
- (instancetype)initWithOutput:(void (^)(NSString *line))output;
- (void)send:(NSString *)command;
- (void)close;
@end
