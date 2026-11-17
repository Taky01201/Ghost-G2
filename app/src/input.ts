// One control layer for every input device. The arm touchpads and the R1 ring send the same
// event types (only the source differs), so screens react to ACTIONS, never to a device.
import { EventSourceType, OsEventTypeList, type EvenHubEvent } from '@evenrealities/even_hub_sdk'

export type Action = 'up' | 'down' | 'select' | 'back' | 'hold' | 'holdEnd'
export type Source = 'glasses' | 'ring' | 'unknown'
export interface Input { action: Action; source: Source }

// CLICK_EVENT is 0 and protobuf drops zero values, so a tap arrives with eventType undefined.
// The default must be applied only when the envelope itself exists (see Even's minimal template).
function typeOf(envelope?: { eventType?: OsEventTypeList }): OsEventTypeList | null {
  if (!envelope) return null
  return envelope.eventType ?? OsEventTypeList.CLICK_EVENT
}

function sourceOf(raw: unknown): Source {
  if (raw === EventSourceType.TOUCH_EVENT_FROM_RING || raw === 2 || raw === 'TOUCH_EVENT_FROM_RING') return 'ring'
  if (raw === undefined || raw === null) return 'unknown'
  return 'glasses'
}

const MAP: Partial<Record<OsEventTypeList, Action>> = {
  [OsEventTypeList.CLICK_EVENT]: 'select',
  [OsEventTypeList.DOUBLE_CLICK_EVENT]: 'back',
  [OsEventTypeList.SCROLL_TOP_EVENT]: 'up',
  [OsEventTypeList.SCROLL_BOTTOM_EVENT]: 'down',
  [OsEventTypeList.LONG_PRESS_EVENT]: 'hold',
  [OsEventTypeList.LONG_PRESS_RELEASE_EVENT]: 'holdEnd',
}

/** Turn one SDK event into at most one action. Text-container events win over system events. */
export function toInput(event: EvenHubEvent): Input | null {
  const sys = event.sysEvent
  const sysType = typeOf(sys)
  // Long press always arrives on sysEvent, whichever container captures.
  if (sysType === OsEventTypeList.LONG_PRESS_EVENT || sysType === OsEventTypeList.LONG_PRESS_RELEASE_EVENT) {
    return { action: MAP[sysType]!, source: 'unknown' }
  }
  const envelopes: Array<{ type: OsEventTypeList | null; src: unknown }> = [
    { type: typeOf(event.textEvent), src: undefined },
    { type: typeOf(event.listEvent), src: undefined },
    { type: sysType, src: sys?.eventSource },
  ]
  for (const e of envelopes) {
    if (e.type === null) continue
    const action = MAP[e.type]
    if (action) return { action, source: sourceOf(e.src) }
  }
  return null
}

export function isExit(event: EvenHubEvent): boolean {
  const t = typeOf(event.sysEvent)
  return t === OsEventTypeList.SYSTEM_EXIT_EVENT || t === OsEventTypeList.ABNORMAL_EXIT_EVENT
}
