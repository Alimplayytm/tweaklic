#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef struct CHSFEngine CHSFEngine;
typedef void (*CHSFOutput)(const char *line, void *context);
CHSFEngine *CHSFCreate(CHSFOutput output, void *context);
void CHSFCommand(CHSFEngine *engine, const char *command);
void CHSFDestroy(CHSFEngine *engine);
#ifdef __cplusplus
}
#endif
