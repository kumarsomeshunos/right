/** A click, reduced to what decides who gets the keyboard. */
export type Click = {
  /** The element that holds the cursor once the click is over. */
  focused: { tagName: string; type?: string } | null
  /** It landed on a button, the title bar or a slider, where no text can be selected. */
  onControl: boolean
  selectedText: string
}

/** The pause slider is an input too, but nothing is typed into it. */
const SLIDER = 'range'

/** Right keeps the keyboard only to type or to copy. After any other click it goes back to the app behind. */
export function needsKeyboard({ focused, onControl, selectedText }: Click): boolean {
  if (focused?.tagName === 'TEXTAREA') return true
  if (focused?.tagName === 'INPUT' && focused.type !== SLIDER) return true
  // Text selected earlier stays selected when a button is clicked, and must not hold the keyboard then.
  return !onControl && selectedText !== ''
}
