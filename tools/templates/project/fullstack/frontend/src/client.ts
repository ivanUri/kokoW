export type Health = { status: string; frontend: string };

export async function health(baseUrl = "http://127.0.0.1:8080"): Promise<Health> {
  const response = await fetch(`${baseUrl}/health`);
  if (!response.ok) throw new Error(`health request failed: ${response.status}`);
  return (await response.json()) as Health;
}
