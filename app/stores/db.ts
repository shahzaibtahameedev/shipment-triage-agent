import "dotenv/config";
import { type BaseCheckpointSaver, MemorySaver } from "@langchain/langgraph";
import { PostgresSaver } from "@langchain/langgraph-checkpoint-postgres";

const LOCAL_DATABASE_URL = "postgresql://agent:agent@localhost:5432/agentdb";
const CONFIGURED_DATABASE_URL = process.env.DATABASE_URL ?? "";

export const DATABASE_URL = CONFIGURED_DATABASE_URL || LOCAL_DATABASE_URL;

// Without DATABASE_URL, checkpoints live in memory and are lost on restart
export const USES_POSTGRES = CONFIGURED_DATABASE_URL !== "";

export function createPostgresCheckpointer(): PostgresSaver {
  const checkpointer = PostgresSaver.fromConnString(DATABASE_URL);

  return checkpointer;
}

export async function createCheckpointer(): Promise<BaseCheckpointSaver> {
  if (!USES_POSTGRES) {
    const memoryCheckpointer = new MemorySaver();

    return memoryCheckpointer;
  }

  const postgresCheckpointer = createPostgresCheckpointer();
  await postgresCheckpointer.setup();

  return postgresCheckpointer;
}

export async function closeCheckpointer(checkpointer: BaseCheckpointSaver): Promise<void> {
  if (checkpointer instanceof PostgresSaver) {
    await checkpointer.end();
  }
}
