# Writing rules

How to write a page in `docs/`. The model is [Change an API secret](runbooks/deploy-api.md): match its length, its tone and its form.

## Choose the page

| Folder | A page here | The reader |
| --- | --- | --- |
| `runbooks/` | Gets one job done, step by step | Has a task or an alert now |
| `guides/` | Tells how to work with one part | Wants to look something up |
| `architecture/` | Shows how the parts fit | Wants to understand |

Name the file after the task or the part: `deploy-api.md`, `secrets.md`. Add each new page to [the landing page](README.md).

Do not rename `19-o11y-alerts.md` or its headings. The alerts link to them.

## Write

- Use common words and short sentences. Give one instruction in each sentence.
- Start with one sentence that says what the reader gets.
- Write a fact on one page, and link to it from the others. Repeat only commands that a person runs under pressure.
- Remove history, reasons and internals, unless the reader needs them to decide.
- Keep task IDs, plans and notes out of the docs. This repository is public: no secret, no private address, no tailnet name.

## Steps

- Write a step only when the reader must do it.
- Give one plain, complete command for each step, as a person types it. No loops and no scripts.
- Write what the reader must replace as `<version>`, and say so in the step.
- Add **You see** only after a step that can fail. Use the exact text that the tool prints.
- Write staging and production in full, with a stop between them.
- Put a warning before the step, never after it.

## GitHub features

| Use | For |
| --- | --- |
| Alerts | A stop, a live change or a loss of data. At most one in each part, and not inside a list. |
| Task lists | Before you start, and Review |
| `<details>` | Long files and rare cases |
| Mermaid | A flow with a branch, or with 3 or more systems |
| Relative links | Every link inside this repository |

## Template: runbook

````markdown
# <Verb> <thing>

<One sentence: what you get.>

**[Staging](#1-staging)** → **[Review](#2-review)** → **[Production](#3-production)** · **[Rollback](#rollback)** · **[Problems](#problems)**

## Before you start

- [ ] <A condition that you can check.>

## 1. Staging

1. <One action.>

   ```bash
   <one complete command>
   ```

   **You see:** <the exact text>.\
   **If not:** go to [Problems](#problems).

## 2. Review

> [!IMPORTANT]
> Stop here. Start production only when each box is true.

- [ ] <What works on staging.>

## 3. Production

> [!WARNING]
> This changes the live site.

## Rollback

> [!CAUTION]
> <The mistake that makes it worse.>

## Problems

| You see | Do this |
| --- | --- |
````

If there is no staging, name the parts after the phases of the job. Keep one stop before the step that you cannot undo.

## Template: guide

```markdown
# <Thing>

<One sentence: what it is.>

<A small diagram, if parts connect.>

| Task | Go to |
| --- | --- |

## <Topic>

<A table, or a few sentences.>

## Limits

- <What surprises people.>
```

## Before you open a pull request

- [ ] Each command, path and link exists today.
- [ ] You ran the steps, or a person who knows them read them.
