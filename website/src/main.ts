import './style.css'
import { bootRuntime } from './runtime'

const canvas = document.querySelector<HTMLCanvasElement>('#canvas')
const overlay = document.querySelector<HTMLElement>('#boot-overlay')
const title = document.querySelector<HTMLElement>('#boot-title')
const status = document.querySelector<HTMLElement>('#boot-status')
const fill = document.querySelector<HTMLElement>('#boot-fill')

if (canvas && overlay && status && fill) {
  void bootRuntime({ canvas, overlay, title, status, fill })
}
