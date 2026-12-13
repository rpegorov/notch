// Narrow test-only declarations for IINA's locally installed libmpv.
typedef struct mpv_handle mpv_handle;
mpv_handle *mpv_create(void);
int mpv_initialize(mpv_handle *);
int mpv_set_option_string(mpv_handle *, const char *, const char *);
char *mpv_get_property_string(mpv_handle *, const char *);
int mpv_set_property_string(mpv_handle *, const char *, const char *);
int mpv_command(mpv_handle *, const char **);
void mpv_free(void *);
void mpv_terminate_destroy(mpv_handle *);
