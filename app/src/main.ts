import { waitForEvenAppBridge } from '@evenrealities/even_hub_sdk'
import { App } from './app'
import { DEFAULT_BRAIN, type BrainSettings } from './brain'
import { isExit, toInput } from './input'
import { mountPhonePage } from './phone'
import { Store } from './store'
import { Ui } from './ui'

const bridge = await waitForEvenAppBridge()
const store = new Store(bridge)
const brainSettings = await store.get<BrainSettings>('brain', DEFAULT_BRAIN)

const ui = new Ui(bridge)
const app = new App(ui, store, brainSettings.url ? brainSettings : DEFAULT_BRAIN)

const unsubscribe = bridge.onEvenHubEvent(event => {
  if (isExit(event)) { unsubscribe(); return }
  const input = toInput(event)
  if (input) app.handle(input.action, input.source)
})

mountPhonePage(app)
await app.start()
