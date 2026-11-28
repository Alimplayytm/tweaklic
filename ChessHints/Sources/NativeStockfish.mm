#import "NativeStockfish.h"
#include "StockfishAPI.h"
#include <atomic>
#include <memory>

struct CHSFSession {
    CHSFEngine *engine = nullptr; // Access only on the serial command queue.
    std::atomic<bool> closed{false};
    void (^output)(NSString *);
    ~CHSFSession() { CHSFDestroy(engine); }
};

static void CHSFReceive(const char *line, void *context) {
    CHSFSession *session = static_cast<CHSFSession *>(context);
    if (session->closed.load()) return;
    @autoreleasepool {
        NSString *value = [NSString stringWithUTF8String:line];
        if (value) session->output(value);
    }
}

@implementation CHNativeStockfish {
    dispatch_queue_t _commands;
    std::shared_ptr<CHSFSession> _session;
}
- (instancetype)initWithOutput:(void (^)(NSString *))output {
    if ((self = [super init])) {
        _commands = dispatch_queue_create("com.chesshints.stockfish", DISPATCH_QUEUE_SERIAL);
        _session = std::make_shared<CHSFSession>();
        _session->output = [output copy];
    }
    return self;
}
- (void)send:(NSString *)command {
    auto session = _session;
    if (!session) return;
    NSString *value = [command copy];
    dispatch_async(_commands, ^{
        if (session->closed.load()) return;
        if (!session->engine) session->engine = CHSFCreate(CHSFReceive, session.get());
        if (session->engine) CHSFCommand(session->engine, value.UTF8String);
    });
}
- (void)close {
    auto session = _session;
    if (!session) return;
    session->closed.store(true);
    dispatch_async(_commands, ^{
        CHSFDestroy(session->engine);
        session->engine = nullptr;
    });
    _session.reset();
}
- (void)dealloc { [self close]; }
@end
