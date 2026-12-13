CREATE TABLE workspaces (
    id uuid PRIMARY KEY,
    rev_vector jsonb NOT NULL,
    zone enum('A')
);
