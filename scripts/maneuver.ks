// maneuver.ks - Execute the next maneuver node.
// Usage: plan a node, then RUN maneuver.

RUNONCEPATH("execute_maneuver").

IF HASNODE {
  execute_maneuver_node(NEXTNODE).
} ELSE {
  PRINT "No maneuver node planned.".
}
