# Verification-code email

Cognito emails a code when someone signs up, asks for the code again, changes their email address or resets their password. All four use one template: Polish HTML with a light design and a dark one that the reader's mail app picks. The template is kept in Terraform.

| Piece   | Where                                                                                                                                                                                  |
| ------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Subject and body | `verification_message_template` in `cognito.tf`, rendered in `email.tf` from `email/verification-code.html.tftpl`                                                            |
| Logo    | `email/logo.png` → media bucket key `email/logo-<first 8 hex chars of its MD5>.png` (`aws_s3_object.email_logo`), served from the media distribution                                    |
| Sender  | Unchanged: Cognito's default `no-reply@verificationemail.com` (`COGNITO_DEFAULT`, about 50 emails a day)                                                                                |

## Text

All of these are decisions, not accidents:

- **Polish only**, informal with a capitalised "Ty", and gender-neutral ("Nie spodziewasz się…", "poproszono"). There is no English version and no language selection.
- **Generic wording.** One email serves four flows, so it never says "sign-in" (Cognito sends no sign-in code email: email OTP and email MFA need the SES sender). The code is used "w Formulated", which covers the app and the back office.
- **Expiry reads "Użyj go w ciągu godziny".** A sign-up confirmation code lasts 24 hours and a password-reset code 1 hour, so "within an hour" is true for both. Never write a single figure.
- **No code in the subject** (`Twój kod weryfikacyjny Formulated`). Cognito documents substituting `{####}` only in the body.
- **The code is one string with letter spacing.** Cognito substitutes all six digits at once, in the body and in a custom-message Lambda alike, so the digits can't be boxed individually. Never use real spaces between them: copying the code would include them. The placeholder appears exactly once, so the hidden preview line doesn't repeat the code.
- **Footer.** `formulated.app` and `Kontakt` (`https://formulated.app/#contact`) are fixed links in the template. The year comes from `plantimestamp()`, so the first plan of each new year shows a template change; that is accepted.
- The mockup's "long-press to copy" tip is dropped.

## Light and dark

Light is the default and is written inline on every element, because Gmail and others ignore or strip `<style>`. Dark comes from the `color-scheme` meta, a `prefers-color-scheme` block and Outlook.com's `[data-ogsc]` (text) / `[data-ogsb]` (background) block. Each lives in its own `<style>` element, so a client that discards one still gets the others.

| Client                                          | Result                                                                                                              |
| ----------------------------------------------- | ------------------------------------------------------------------------------------------------------------------- |
| Apple Mail (macOS, iOS) and others with `prefers-color-scheme` | Follow the system setting                                                                            |
| Outlook.com                                     | Uses the `data-og*` rules                                                                                            |
| Gmail on the web                                | Always light                                                                                                         |
| Gmail apps                                      | Show the light design and darken it themselves in dark mode, ignoring the dark CSS. There are deliberately no Gmail-specific hacks |
| Outlook for Windows                             | Light, with square corners and no shadow                                                                              |

The header is the logo icon as an image plus the word "Formulated" as live text, not the wordmark PNGs. In dark mode the Gmail apps darken the background but not images, so a black-text wordmark would vanish and the white one can't be swapped in. Live text is recoloured by every client and stays readable when images are blocked.

## Changing the logo

Replace `email/logo.png`: a square PNG, 96 × 96, with transparent corners (shown at 32 px in the header and 28 px in the footer). From the app's logo:

```bash
sips -Z 96 ../supple-ai-frontend/public/logo.png --out email/logo.png
```

Then plan and apply. The new content gets a new key, so Terraform uploads it, deletes the old object and puts the new URL into the email in the same apply; no CloudFront invalidation is needed. Emails sent earlier lose their logo, which doesn't matter because their codes have expired. The backend never deletes keys it didn't store, so it leaves the `email/` prefix alone.

## Changing the text or design

- Edit the template and keep `{####}` exactly once. `${logo_url}` and `${year}` are Terraform's variables; write `$${` or `%%{` for a literal `${` or `%{`.
- A colour lives in up to three places: the inline style, the `prefers-color-scheme` rule and the `data-og*` rule.
- Cognito allows 20,000 characters including markup and a subject of 1–140 characters. `email.tf` strips indentation to save space (about 7,900 characters now). Two preconditions on the user pool stop a plan whose message misses or repeats the placeholder or is too long.
- To preview, replace the three placeholders by hand, open the file in a browser and switch the scheme with DevTools → Rendering → `prefers-color-scheme`.

## Sender

A custom domain sender means `email_configuration` with `DEVELOPER` and a verified SES identity, which is a separate change. The AWS API reference for `VerificationMessageTemplateType` says the custom subject and message can be set "only if the value of EmailSendingAccount is DEVELOPER", while the developer guide's message-template page sets no such limit, and custom templates on the default sender are common. If AWS ever rejects the template on the default sender, SES is the fix.
