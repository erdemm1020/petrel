// Petrel : la mémoire des onglets, lue seulement quand on la demande (aucune mesure en continu).
#pragma once

#import <WebKit/WebKit.h>

#import "petrel.h"

@class PTab;

namespace petrel {

// Le processus qui fait tourner la page ; 0 si WebKit ne le dit pas (interface privée).
pid_t ProcessOfWeb(WKWebView *web);
// La mémoire d'un processus, comme le Moniteur d'activité la compte ; 0 si inconnue.
uint64_t FootprintOfProcess(pid_t pid);
inline uint64_t MemoryOfTab(WKWebView *web) { return web ? FootprintOfProcess(ProcessOfWeb(web)) : 0; }
inline NSString *MemoryLabel(uint64_t bytes) { return Own(petrel_memory_label(bytes)) ?: @""; }
// « 498 Mo », « endormi », ou vide quand on ne sait pas.
NSString *MemoryState(PTab *tab);

}  // namespace petrel
