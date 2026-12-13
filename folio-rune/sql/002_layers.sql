CREATE TABLE sheet_layers (
    layer_id uuid PRIMARY KEY,
    workspace_id uuid REFERENCES workspaces(id),
    opacity real,
    peel_z real DEFAULT 1.0
);
