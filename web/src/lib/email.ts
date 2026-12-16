// Sends the sign-in code. Without a Resend key (local development) the code
// is printed to the server log instead.
export async function sendCode(email: string, code: string): Promise<void> {
  const key = process.env.RESEND_API_KEY;
  if (!key) {
    console.log(`[dev] sign-in code for ${email}: ${code}`);
    return;
  }
  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from: process.env.EMAIL_FROM ?? "Compartmentalize <signin@justin06lee.dev>",
      to: [email],
      subject: `${code} is your Compartmentalize code`,
      text: `Your sign-in code is ${code}\n\nIt works for 10 minutes. If you didn't ask for it, ignore this email.`,
      html: `<div style="font-family:-apple-system,Helvetica,sans-serif;padding:24px;color:#111">
        <p style="font-size:15px;margin:0 0 16px">Your Compartmentalize sign-in code</p>
        <p style="font-size:32px;font-weight:600;letter-spacing:6px;margin:0 0 16px">${code}</p>
        <p style="font-size:13px;color:#666;margin:0">It works for 10 minutes. If you didn't ask for it, ignore this email.</p></div>`,
    }),
  });
  if (!res.ok) throw new Error(`Resend ${res.status}: ${await res.text()}`);
}
