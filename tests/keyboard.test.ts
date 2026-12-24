import assert from 'node:assert/strict'
import test from 'node:test'
import { type Click, needsKeyboard } from '../src/renderer/keyboard.ts'

const click = (changes: Partial<Click>): Click => ({ focused: null, onControl: false, selectedText: '', ...changes })

test('a click on a button or an empty part gives the keyboard back', () => {
  assert.equal(needsKeyboard(click({ focused: { tagName: 'BUTTON', type: 'submit' }, onControl: true })), false)
  assert.equal(needsKeyboard(click({ focused: { tagName: 'BODY' } })), false)
  assert.equal(needsKeyboard(click({})), false)
})

test('a click in a text box keeps the keyboard', () => {
  assert.equal(needsKeyboard(click({ focused: { tagName: 'INPUT', type: 'text' }, onControl: true })), true)
  assert.equal(needsKeyboard(click({ focused: { tagName: 'INPUT', type: 'password' }, onControl: true })), true)
  assert.equal(needsKeyboard(click({ focused: { tagName: 'TEXTAREA', type: 'textarea' } })), true)
})

test('the pause slider gives the keyboard back', () => {
  assert.equal(needsKeyboard(click({ focused: { tagName: 'INPUT', type: 'range' }, onControl: true })), false)
})

test('selected text keeps the keyboard, so it can be copied', () => {
  assert.equal(needsKeyboard(click({ focused: { tagName: 'BODY' }, selectedText: 'an answer' })), true)
})

test('text selected earlier does not keep the keyboard when a button is clicked', () => {
  assert.equal(needsKeyboard(click({ focused: { tagName: 'BUTTON' }, onControl: true, selectedText: 'an answer' })), false)
})
