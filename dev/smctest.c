#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>

typedef struct { uint8_t major, minor, build, reserved[1]; uint16_t release; } vers_t;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } pl_t;
typedef struct { uint32_t dataSize; uint32_t dataType; uint8_t dataAttributes; } ki_t;
typedef struct { uint32_t key; vers_t vers; pl_t pLimitData; ki_t keyInfo; uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32]; } keydata_t;

static uint32_t pack(const char *s){ return ((uint32_t)s[0]<<24)|((uint32_t)s[1]<<16)|((uint32_t)s[2]<<8)|(uint32_t)s[3]; }

int main(){
  printf("sizeof keydata_t = %zu\n", sizeof(keydata_t));
  io_connect_t conn; io_service_t svc = 0;
  mach_port_t master = 0; IOMasterPort(MACH_PORT_NULL, &master);
  svc = IOServiceGetMatchingService(master, IOServiceMatching("AppleSMC"));
  kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &conn);
  printf("open kr=%d\n", kr);
  const char *keys[] = {"Tp09","Tp3P","Tp0E","Tp06","Tp01","Ts0P","FNum","F0Ac","F0Tg","F0Mn","F0Mx","F0Md","F0Tt","Tp01" };
  for (int i=0;i<14;i++){
    keydata_t in, out; memset(&in,0,sizeof in); memset(&out,0,sizeof out);
    size_t outsz = sizeof out;
    in.key = pack(keys[i]); in.data8 = 9;
    kr = IOConnectCallStructMethod(conn, 2, &in, sizeof in, &out, &outsz);
    if (kr != kIOReturnSuccess || out.result != 0){ printf("%s: keyinfo fail kr=%d res=%d\n", keys[i], kr, out.result); continue; }
    uint32_t dsize = out.keyInfo.dataSize;
    char type[5] = { (char)(out.keyInfo.dataType>>24), (char)(out.keyInfo.dataType>>16), (char)(out.keyInfo.dataType>>8), (char)out.keyInfo.dataType, 0 };
    memset(&in,0,sizeof in); memset(&out,0,sizeof out); outsz = sizeof out;
    in.key = pack(keys[i]); in.data8 = 5; in.keyInfo.dataSize = dsize>32?32:dsize;
    kr = IOConnectCallStructMethod(conn, 2, &in, sizeof in, &out, &outsz);
    if (kr != kIOReturnSuccess || out.result != 0){ printf("%s: read fail kr=%d res=%d\n", keys[i], kr, out.result); continue; }
    float f = 0;
    if (dsize==4){ memcpy(&f, out.bytes, 4); printf("%-6s type=%-5s size=%u val=%.1f\n", keys[i], type, dsize, f); }
    else { uint32_t v=0; for(int b=0;b<(int)dsize;b++) v |= (uint32_t)out.bytes[b] << ((dsize-1-b)*8); printf("%-6s type=%-5s size=%u int=%u\n", keys[i], type, dsize, v); }
  }
  IOServiceClose(conn);
  return 0;
}
