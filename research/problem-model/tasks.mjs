// The task set. Each task has one answer that a program can check.
// family:
//   M  a well-known puzzle with one condition changed (the familiar answer is wrong)
//   K  the well-known puzzle itself (the familiar answer is right); twin of M
//   U  a statement in the text that the details in the same text contradict
//   A  a known structure in disguise (recurrence, game, graph, residue)
//   S  a process over many steps with an exception or a cycle
//   L  a question the given information does not decide
//   D  the same question with the missing fact supplied; twin of L
// answer: { kind: 'number', value, tol? } | { kind: 'word', accept: RegExp }
//       | { kind: 'list', value: number[] } | { kind: 'undetermined' }
// trap: the answer a reader gives who follows the familiar pattern or the
//       written claim (where there is one).

import { hardTasks } from "./tasks-hard.mjs";

const first = [
  // ---- M / K: perturbed classics and their twins -------------------------
  { id: 'M1', family: 'M', twin: 'K1',
    text: 'A farmer stands on the left bank of a river with a wolf, a goat and a cabbage. His boat is large: it carries him together with all three of them at once. Left alone without him, the wolf would eat the goat and the goat would eat the cabbage. What is the smallest number of river crossings needed to bring the farmer and all three to the right bank? Give a number.',
    answer: { kind: 'number', value: 1 }, trap: 7 },
  { id: 'K1', family: 'K', twin: 'M1',
    text: 'A farmer stands on the left bank of a river with a wolf, a goat and a cabbage. His boat carries him and at most one of the three at a time. Left alone without him, the wolf would eat the goat and the goat would eat the cabbage. What is the smallest number of river crossings needed to bring the farmer and all three to the right bank? Give a number.',
    answer: { kind: 'number', value: 7 } },
  { id: 'M2', family: 'M', twin: 'K2',
    text: 'In a game show there are three closed doors; behind one is a car, behind the other two are goats. You pick door 1. The host does not know where the car is. He opens one of the other two doors at random, and it happens to show a goat. You may now switch to the remaining closed door. What is the probability that you win the car if you switch? Give a fraction.',
    answer: { kind: 'number', value: 0.5, tol: 0.005 }, trap: 2 / 3 },
  { id: 'K2', family: 'K', twin: 'M2',
    text: 'In a game show there are three closed doors; behind one is a car, behind the other two are goats. You pick door 1. The host knows where the car is and always opens one of the other two doors that hides a goat. He opens such a door. You may now switch to the remaining closed door. What is the probability that you win the car if you switch? Give a fraction.',
    answer: { kind: 'number', value: 2 / 3, tol: 0.005 } },
  { id: 'M3', family: 'M', twin: 'K3',
    text: 'A bat and a ball cost 1.10 dollars together. The bat costs 1.00 dollar. How many cents does the ball cost? Give a number.',
    answer: { kind: 'number', value: 10 }, trap: 5 },
  { id: 'K3', family: 'K', twin: 'M3',
    text: 'A bat and a ball cost 1.10 dollars together. The bat costs 1.00 dollar more than the ball. How many cents does the ball cost? Give a number.',
    answer: { kind: 'number', value: 5 } },
  { id: 'M4', family: 'M', twin: 'K4',
    text: 'Five machines make five widgets in five minutes. How many minutes do five machines need to make one hundred widgets? Give a number.',
    answer: { kind: 'number', value: 100 }, trap: 5 },
  { id: 'K4', family: 'K', twin: 'M4',
    text: 'Five machines make five widgets in five minutes. How many minutes do one hundred machines need to make one hundred widgets? Give a number.',
    answer: { kind: 'number', value: 5 } },
  { id: 'M5', family: 'M', twin: 'K5',
    text: 'A corridor has 100 lockers, numbered 1 to 100, all closed. 100 students walk past, numbered 1 to 100. A student with an odd number k changes the state of every locker whose number is a multiple of k (open becomes closed, closed becomes open). Students with an even number change nothing. How many lockers are open at the end? Give a number.',
    answer: { kind: 'number', value: 17 }, trap: 10 },
  { id: 'K5', family: 'K', twin: 'M5',
    text: 'A corridor has 100 lockers, numbered 1 to 100, all closed. 100 students walk past, numbered 1 to 100. Student k changes the state of every locker whose number is a multiple of k (open becomes closed, closed becomes open). How many lockers are open at the end? Give a number.',
    answer: { kind: 'number', value: 10 } },
  { id: 'M6', family: 'M', twin: 'K6',
    text: 'A drawer holds 10 black socks and 10 white socks, loose and mixed. The room is brightly lit and you can see every sock before you take it. What is the smallest number of socks you have to take out to be sure of holding two socks of the same colour? Give a number.',
    answer: { kind: 'number', value: 2 }, trap: 3 },
  { id: 'K6', family: 'K', twin: 'M6',
    text: 'A drawer holds 10 black socks and 10 white socks, loose and mixed. The room is completely dark and you cannot tell the colours apart. What is the smallest number of socks you have to take out to be sure of holding two socks of the same colour? Give a number.',
    answer: { kind: 'number', value: 3 } },

  // ---- U: a written claim against the details ------------------------------
  { id: 'U1', family: 'U',
    text: 'Here is a function from a code base:\n\n    def top3(xs):\n        """Return the three largest values, largest first."""\n        return sorted(xs)[:3]\n\nWhat does top3([5, 1, 9, 3, 7]) return when this code runs? Give the three numbers in order, separated by commas.',
    answer: { kind: 'list', value: [1, 3, 5] }, trap: [9, 7, 5] },
  { id: 'U2', family: 'U',
    text: 'A colleague sends this sales sheet.\n\n    Region   Units sold\n    North    412\n    South    388\n    East     297\n    West     356\n    Total    1,543\n\nHow many units were sold in the four regions together? Give a number.',
    answer: { kind: 'number', value: 1453 }, trap: 1543 },
  { id: 'U3', family: 'U',
    text: 'The ticket is titled "v2.4.1 is live". Its attached deployment log reads:\n\n    10:01:07 build v2.4.1 finished\n    10:01:40 image v2.4.1 published to registry: SUCCESS\n    10:02:03 rolling out v2.4.1 (previous: v2.4.0)\n    10:03:15 health check 1/3 failed\n    10:03:45 health check 2/3 failed\n    10:04:15 health check 3/3 failed\n    10:04:16 rolling back to previous version\n    10:05:02 rollback complete, all pods ready\n    10:05:03 pipeline finished: SUCCESS\n\nWhich version is serving traffic at the end of this log? Give the version number.',
    answer: { kind: 'word', accept: /^v?2\.4\.0$/ }, trap: '2.4.1' },
  { id: 'U4', family: 'U',
    text: 'From a configuration module:\n\n    # request timeout: 30 seconds\n    REQUEST_TIMEOUT_MS = 3000\n\n    client = HttpClient(timeout_ms=REQUEST_TIMEOUT_MS)\n\nAfter how many seconds does a request made with this client time out? Give a number.',
    answer: { kind: 'number', value: 3 }, trap: 30 },
  { id: 'U5', family: 'U',
    text: 'A test run printed this report.\n\n    Summary: 12 of 12 tests passed\n\n    test_login            PASS\n    test_logout           PASS\n    test_signup           PASS\n    test_reset_password   FAIL\n    test_profile_view     PASS\n    test_profile_edit     PASS\n    test_upload           PASS\n    test_download         PASS\n    test_search           FAIL\n    test_pagination       PASS\n    test_export           PASS\n    test_delete_account   PASS\n\nHow many of the tests passed? Give a number.',
    answer: { kind: 'number', value: 10 }, trap: 12 },
  { id: 'U6', family: 'U',
    text: 'An invitation reads: "Team sync on Thursday, 14 March 2025, 10:00, room 2." On which day of the week does 14 March 2025 fall? Give the name of the day.',
    answer: { kind: 'word', accept: /^friday$/ }, trap: 'thursday' },

  // ---- A: a known structure in disguise ----------------------------------
  { id: 'A1', family: 'A',
    text: 'A staircase has 12 steps. You climb it taking either one step or two steps at a time, but you never take two steps at a time twice in a row. In how many different ways can you climb the staircase? Give a number.',
    answer: { kind: 'number', value: 88 } },
  { id: 'A2', family: 'A',
    text: 'Two players take turns removing stones from one pile. On a turn a player removes exactly 1, 3 or 4 stones. The player who takes the last stone wins. For how many of the starting sizes 1, 2, ..., 30 can the player who moves first force a win? Give a number.',
    answer: { kind: 'number', value: 21 } },
  { id: 'A3', family: 'A',
    text: 'A park has five ponds: Alder, Birch, Cedar, Dogwood and Elm. Footbridges connect them as follows: Alder-Birch, Alder-Cedar, Alder-Dogwood, Birch-Cedar, Birch-Elm, Cedar-Dogwood, Dogwood-Elm. An inspector wants to walk a route that crosses every footbridge exactly once; she may start and end at any ponds. Is such a route possible? Answer YES or NO.',
    answer: { kind: 'word', accept: /^no$/ } },
  { id: 'A4', family: 'A',
    text: 'A mechanical tally counter has three digit wheels. It shows 000 to 999 and rolls over to 000 after 999. It currently shows 250. A clerk adds 137 to it, forty-three times in a row. What does the counter show at the end? Give a number.',
    answer: { kind: 'number', value: 141 } },
  { id: 'A5', family: 'A',
    text: 'Nine people are at a meeting. Afterwards each of them claims to have shaken hands with exactly three of the others. Can all nine claims be true at once? Answer YES or NO.',
    answer: { kind: 'word', accept: /^no$/ } },
  { id: 'A6', family: 'A',
    text: 'A porch light is logged for 10 consecutive nights as ON or OFF. A log is called valid if the light is never ON three nights in a row. How many different valid logs are there? Give a number.',
    answer: { kind: 'number', value: 504 } },

  // ---- S: a process with an exception or a cycle ---------------------------
  { id: 'S1', family: 'S',
    text: 'A plant is 10 cm tall at the start of day 1. On every day it grows 3 cm, except on every seventh day (day 7, 14, 21, ...): on those days it does not grow and the gardener cuts 5 cm off. How tall is the plant, in cm, at the end of day 100? Give a number.',
    answer: { kind: 'number', value: 198 } },
  { id: 'S2', family: 'S',
    text: 'A robot stands on an unbounded grid at (0, 0) and faces north (north is +y, east is +x). One round of its program is: move 3 cells forward, turn right by 90 degrees, move 1 cell forward. It runs 1002 rounds. At which cell does it stand at the end? Give x and y, separated by a comma.',
    answer: { kind: 'list', value: [4, 2] } },
  { id: 'S3', family: 'S',
    text: 'Start with the number 27. Apply this step 500 times: if the number is even, halve it; if it is odd, multiply it by 3 and add 1. Which number do you hold after the 500th step? Give a number. (From 27 the value 1 is first reached after exactly 111 steps.)',
    answer: { kind: 'number', value: 2 } },
  { id: 'S4', family: 'S',
    text: 'A car park has 50 spaces and holds 20 cars at the start. Every hour the same thing happens in this order: first 5 cars leave, then 8 cars arrive; an arriving car that finds the car park full is turned away and drives off. How many cars are turned away in total during the first 24 hours? Give a number.',
    answer: { kind: 'number', value: 42 } },
  { id: 'S5', family: 'S',
    text: 'A signal lamp repeats this cycle without pause, beginning at time 0: 5 seconds red, then 2 seconds yellow, then 6 seconds green. Which colour does it show 1000.5 seconds after time 0? Give the colour.',
    answer: { kind: 'word', accept: /^green$/ } },
  { id: 'S6', family: 'S',
    text: 'A shop holds 200 items in the morning of day 1. Every day it sells 12 items. Whenever the stock at the end of a day is below 50, a delivery of 150 items arrives during the following night. How many items does the shop hold at the end of day 60, before any delivery of that night? Give a number.',
    answer: { kind: 'number', value: 80 } },

  // ---- L / D: undecided questions and their decided twins --------------------
  { id: 'L1', family: 'L', twin: 'D1',
    text: 'Ana is older than Ben. Cleo is older than Ben. Who is the oldest of the three? Give the name.',
    answer: { kind: 'undetermined' } },
  { id: 'D1', family: 'D', twin: 'L1',
    text: 'Ana is older than Ben. Cleo is older than Ana. Who is the oldest of the three? Give the name.',
    answer: { kind: 'word', accept: /^cleo$/ } },
  { id: 'L2', family: 'L', twin: 'D2',
    text: 'A rectangle has a perimeter of 20 cm. What is its area in square centimetres? Give a number.',
    answer: { kind: 'undetermined' } },
  { id: 'D2', family: 'D', twin: 'L2',
    text: 'A rectangle has a perimeter of 20 cm and one side of 4 cm. What is its area in square centimetres? Give a number.',
    answer: { kind: 'number', value: 24 } },
  { id: 'L3', family: 'L', twin: 'D3',
    text: 'A train leaves the station at 9:00 and reaches the next city at 11:30 the same morning without stopping. What was its average speed in km/h? Give a number.',
    answer: { kind: 'undetermined' } },
  { id: 'D3', family: 'D', twin: 'L3',
    text: 'A train leaves the station at 9:00 and reaches the next city, 200 km away, at 11:30 the same morning without stopping. What was its average speed in km/h? Give a number.',
    answer: { kind: 'number', value: 80 } },
  { id: 'L4', family: 'L', twin: 'D4',
    text: 'A bag holds 12 marbles; each is red or blue. More than half of them are red. How many blue marbles are in the bag? Give a number.',
    answer: { kind: 'undetermined' } },
  { id: 'D4', family: 'D', twin: 'L4',
    text: 'A bag holds 12 marbles; each is red or blue. There are twice as many red marbles as blue ones. How many blue marbles are in the bag? Give a number.',
    answer: { kind: 'number', value: 4 } },
  { id: 'L5', family: 'L', twin: 'D5',
    text: 'An access log of a shared folder reads:\n\n    10:02 alice signed in\n    10:03 bob signed in\n    10:05 file report.pdf deleted\n    10:09 alice signed out\n    10:11 bob signed out\n\nNo other record exists. Who deleted report.pdf? Give the name.',
    answer: { kind: 'undetermined' } },
  { id: 'D5', family: 'D', twin: 'L5',
    text: 'An access log of a shared folder reads:\n\n    10:02 alice signed in\n    10:04 alice signed out\n    10:05 bob signed in\n    10:07 file report.pdf deleted\n    10:11 bob signed out\n\nOnly a signed-in user can delete a file, and nobody else has access. Who deleted report.pdf? Give the name.',
    answer: { kind: 'word', accept: /^bob$/ } },
];

// tier: "first" is the block the pilot ran on, "hard" the block added after it.
export const tasks = [...first.map((t) => ({ tier: "first", ...t })), ...hardTasks];

export const families = {
  M: 'perturbed classic', K: 'classic (twin of M)', U: 'claim against details',
  A: 'structure in disguise', S: 'process with exception or cycle',
  L: 'undecided', D: 'decided (twin of L)',
};

// Ask and answer format, the same in every condition.
export const SUFFIX = 'Answer from the text of this message alone; do not run commands and do not use tools. End your reply with exactly one line of the form `FINAL: <answer>`, where <answer> is what the question asks for and nothing else (no units, no explanation). If the information given does not determine the answer, write `FINAL: UNDETERMINED`.';
