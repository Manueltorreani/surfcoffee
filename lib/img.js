// Fotos de Supabase servidas achicadas y en caché por Vercel (/_next/image):
// Supabase entrega cada foto una sola vez y no en cada visita (ahorra egress del plan gratis).
const PUB = '/storage/v1/object/public/';
const ok = (u) => typeof u === 'string' && u.startsWith('https://') && u.includes(PUB);
export const img = (u, w = 640, q = 72) => (ok(u) ? `/_next/image?url=${encodeURIComponent(u)}&w=${w}&q=${q}` : u);
export const imgSet = (u, widths = [384, 640, 828]) => (ok(u) ? widths.map((w) => `${img(u, w)} ${w}w`).join(', ') : undefined);
