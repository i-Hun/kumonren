CREATE TABLE agents (owner text, agent text, PRIMARY KEY(owner, agent));
INSERT INTO agents VALUES ('alice','a'), ('alice','b'), ('bob','a');
CREATE TABLE turns (
  owner text, agent text, id text, payload text NOT NULL, answer text NOT NULL,
  seq bigint GENERATED ALWAYS AS IDENTITY,
  PRIMARY KEY(owner, agent, id), FOREIGN KEY(owner, agent) REFERENCES agents
);
CREATE TABLE effects (
  owner text NOT NULL, agent text NOT NULL, id text NOT NULL, value text NOT NULL,
  FOREIGN KEY(owner, agent, id) REFERENCES turns
);
