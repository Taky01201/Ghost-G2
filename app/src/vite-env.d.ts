/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** Testing only: send ChatGPT requests to a fake server instead of api.openai.com. */
  readonly VITE_OPENAI_URL?: string
  /** Testing only: a stand-in key for that fake server. */
  readonly VITE_OPENAI_KEY?: string
}
