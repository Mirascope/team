#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>
void team_free(char *);
char *team_profile_metadata(const uint8_t *,size_t);
char *team_prepare_private(const char *,const char *,const char *);
char *team_prepare(const char *, const char *);
char *team_sign(const char *,const char *,const uint8_t *,size_t,const char *,const char *);
void team_cancel_pair(uint64_t);
bool team_matches_service(const uint8_t *,size_t,const char *,const char *);
char *team_pair(const char *,const char *,uint64_t,void (*)(const char *),bool (*)(const uint8_t *,size_t));
char *team_device(uint16_t,const uint8_t *,size_t,const char *,const char *,const char *,const char *,void (*)(const char *));
char *team_loopback(const uint8_t *,const uint8_t *);
void team_stop(void);
