// Pure pieces of send-digest (Wave 2, 075), tested from apps/web/lib/digest.test.ts.

import type { EmailLayout } from '../_shared/email.ts'

/** Lines come from digest_lines() in SQL: fixed sentences, never user text. */
export function digestPush(lines: string[]) {
  return {
    title: 'Washed up today',
    body: lines.length === 1 ? lines[0] : `${lines[0]} And ${lines.length - 1} more small things.`,
    url: '/cabin',
  }
}

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!)

export function digestEmail(lines: string[], appUrl: string): { subject: string; layout: EmailLayout; text: string } {
  return {
    subject: 'Washed up today',
    layout: {
      title: 'Washed up today',
      preheader: lines[0] ?? '',
      eyebrow: 'Your daily tide',
      heading: 'A few things washed up',
      paragraphs: lines.map(esc),
      cta: { label: 'Open your Cabin', href: `${appUrl}/cabin` },
      footer: 'One note a day, at the hour you chose. Change it or turn it off in Settings.',
    },
    text: `${lines.join('\n')}\n\nOpen your Cabin: ${appUrl}/cabin\n\nChange the hour or turn this off in Settings.`,
  }
}
