//go:build darwin && arm64

package main

import "github.com/ebitengine/purego/objc"

// NSActivityOptions bits (Foundation/NSProcessInfo.h).
const (
	activityUserInitiatedAllowingIdleSystemSleep = 0x00EFFFFF
	activityLatencyCritical                      = 0xFF00000000
)

// preventAppNap tells macOS that this process is doing user-initiated,
// latency-critical work, so App Nap does not demote it to background
// priority while its windows are hidden or behind other apps.
//
// Without it, a gallery or live window left in the background drops to
// scheduler priority 4. On a loaded machine it then gets almost no CPU:
// ctl requests are queued by the kernel but never accepted, and signals
// are handled minutes late, which looks exactly like a deadlock.
//
// The activity lasts for the life of the process.
func preventAppNap(reason string) {
	info := objc.ID(objc.GetClass("NSProcessInfo")).Send(objc.RegisterName("processInfo"))
	if info == 0 {
		return
	}
	str := objc.ID(objc.GetClass("NSString")).Send(objc.RegisterName("stringWithUTF8String:"), reason)
	token := info.Send(objc.RegisterName("beginActivityWithOptions:reason:"),
		uint64(activityUserInitiatedAllowingIdleSystemSleep|activityLatencyCritical), str)
	if token != 0 {
		// Keep the activity token alive; it ends when released.
		token.Send(objc.RegisterName("retain"))
	}
}
