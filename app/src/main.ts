import { waitForEvenAppBridge } from '@evenrealities/even_hub_sdk'
import { App } from './app'
import { isExit, toInput } from './input'
import { mountPhonePage } from './phone'
import { Store } from './store'
import { Ui } from './ui'

const bridge = await waitForEvenAppBridge()
const store = new Store(bridge)

const ui = new Ui(bridge)
const app = new App(ui, store)

const unsubscribe = bridge.onEvenHubEvent(event => {
  if (isExit(event)) { unsubscribe(); return }
  const input = toInput(event)
  if (input) app.handle(input.action, input.source)
})

mountPhonePage(app, bridge)
await app.start()
