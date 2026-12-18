#import "memory.h"

#include <libproc.h>
#include <sys/resource.h>

#import "tab.h"

namespace petrel {

pid_t ProcessOfWeb(WKWebView *web) {
  NSString *const key = @"_webProcessIdentifier";
  if (![web respondsToSelector:NSSelectorFromString(key)]) return 0;
  return [[web valueForKey:key] intValue];
}

uint64_t FootprintOfProcess(pid_t pid) {
  if (pid <= 0) return 0;
  rusage_info_v2 usage = {};
  if (proc_pid_rusage(pid, RUSAGE_INFO_V2, reinterpret_cast<rusage_info_t *>(&usage)) != 0) return 0;
  return usage.ri_phys_footprint;
}

NSString *MemoryState(PTab *tab) {
  if (tab.dormant) return @"endormi";
  return MemoryLabel(MemoryOfTab(tab.web));
}

}  // namespace petrel
