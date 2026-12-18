#include "../Sources/smc.h"
void mock_reset(int scenario);
int mock_mode(int fan);
int mock_write_count(void);

void mock_value(const char key[4], const char type[4], const unsigned char *bytes, int size);
