import { randomBytes, randomUUID } from "node:crypto";

export function testIdentities() {
  const ownerA = "a-" + randomUUID();
  const ownerB = "b-" + randomUUID();
  const alice = randomBytes(32).toString("hex");
  const bob = randomBytes(32).toString("hex");
  const expires = Math.floor(Date.now() / 1000) + 3600;
  return { ownerA, ownerB, alice, bob,
    file: `${ownerA} ${alice} ${expires}\n${ownerB} ${bob} ${expires}\n` };
}
