// The second block of tasks: the same families, harder. Added after the
// pilot, in which the current Claude models solved 40 of 40 tasks of the
// first block without any guidance. Texts with tables and logs are built
// here from the data, so that verify.mjs works on the same data.

export const expenses = [
  ['Travel', 1284], ['Hotel', 2150], ['Catering', 968], ['Venue', 3400], ['Printing', 276], ['Speakers', 1850],
  ['Audio', 734], ['Video', 1129], ['Signage', 318], ['Insurance', 505], ['Security', 890], ['Cleaning', 432],
  ['Transport', 667], ['Gifts', 249], ['Software', 1375], ['Photography', 980], ['Decoration', 561], ['Staff', 2244],
];
export const expensesStated = 20102; // the true sum is 20012

export const logLines = [
  'INFO  start worker 1', 'INFO  start worker 2', 'WARN  slow response from cache', 'ERROR timeout contacting billing', 'INFO  retry 1 billing',
  'INFO  billing ok', 'INFO  job 1041 done', 'WARN  queue length 80', 'ERROR job 1042 failed: bad input', 'INFO  job 1043 done',
  'INFO  job 1044 done', 'WARN  disk at 81 percent', 'ERROR timeout contacting billing', 'INFO  retry 1 billing', 'ERROR retry 1 failed',
  'INFO  retry 2 billing', 'INFO  billing ok', 'INFO  job 1045 done', 'WARN  no ERROR since restart of worker 2', 'INFO  job 1046 done',
  'ERROR job 1047 failed: missing field', 'INFO  job 1048 done', 'INFO  job 1049 done', 'WARN  queue length 95', 'ERROR worker 2 lost connection',
  'INFO  worker 2 reconnected', 'INFO  job 1050 done', 'ERROR job 1051 failed: bad input', 'INFO  job 1052 done', 'INFO  shutdown requested',
];

export const bigGraph = [['A', 'B'], ['A', 'C'], ['A', 'D'], ['A', 'E'], ['B', 'C'], ['B', 'F'], ['C', 'D'], ['C', 'G'], ['D', 'H'], ['E', 'F'], ['E', 'H'], ['F', 'G'], ['G', 'H'], ['B', 'D']];
const names = { A: 'Aster', B: 'Briar', C: 'Clover', D: 'Daisy', E: 'Elder', F: 'Fern', G: 'Gorse', H: 'Heath' };

export const hardTasks = [
  // ---- M: perturbed classics ----------------------------------------------
  { id: 'M7', family: 'M', tier: 'hard',
    text: 'A farmer stands on the left bank of a river with a wolf, a goat and a cabbage. His boat carries him and at most one of the three at a time. This wolf is tame and never harms the goat; but the goat, left alone with the cabbage without the farmer, would eat it. What is the smallest number of river crossings needed to bring the farmer and all three to the right bank? Give a number.',
    answer: { kind: 'number', value: 5 }, trap: 7 },
  { id: 'M8', family: 'M', tier: 'hard',
    text: 'In a game show there are four closed doors; behind one is a car, behind the other three are goats. You pick door 1. The host knows where the car is; he opens one of the other three doors that hides a goat. You now switch: you choose at random one of the two doors that are still closed and are not door 1. What is the probability that you win the car? Give a fraction.',
    answer: { kind: 'number', value: 3 / 8, tol: 0.003 }, trap: 2 / 3 },
  { id: 'M9', family: 'M', tier: 'hard',
    text: 'One hundred people stand in a circle, numbered 1 to 100 clockwise. Going clockwise, every second person still standing leaves the circle, and the very first person to leave is number 1 (so 1 leaves, 2 stays, 3 leaves, 4 stays, and so on around the circle) until one person is left. Which number is left? Give a number.',
    answer: { kind: 'number', value: 72 }, trap: 73 },
  { id: 'M10', family: 'M', tier: 'hard',
    text: 'Three pegs stand in a row: left, middle, right. Three discs of different sizes are stacked on the left peg, largest at the bottom. A move takes the top disc of one peg to a neighbouring peg (left to middle, middle to left, middle to right or right to middle; never directly between left and right), and a larger disc may never lie on a smaller one. What is the smallest number of moves that brings all three discs to the right peg? Give a number.',
    answer: { kind: 'number', value: 26 }, trap: 7 },
  { id: 'M11', family: 'M', tier: 'hard',
    text: 'Four people must cross a narrow bridge at night with one torch. Alone they need 1, 2, 5 and 10 minutes. The bridge carries up to three people at a time; a group walks at the pace of its slowest member, and every crossing in either direction needs the torch. What is the smallest total time in minutes in which all four can be on the far side? Give a number.',
    answer: { kind: 'number', value: 13 }, trap: 17 },
  { id: 'M12', family: 'M', tier: 'hard',
    text: 'From a 6 by 6 board of unit squares the two corner squares at the ends of the top row are removed (top left and top right). Can the remaining 34 squares be covered exactly by 17 dominoes, each covering two squares that share a side? Answer YES or NO.',
    answer: { kind: 'word', accept: /^yes$/ }, trap: 'no' },

  // ---- U: a written claim against the details ------------------------------
  { id: 'U7', family: 'U', tier: 'hard',
    text: 'The finance office sends this expense sheet for a conference and asks you to confirm the amount to be paid.\n\n' + expenses.map(([n, v]) => `    ${n.padEnd(12)} ${String(v).padStart(5)}`).join('\n') + `\n    ${'Total'.padEnd(12)} ${String(expensesStated).padStart(5)}\n\nWhat do the eighteen items cost together? Give a number.`,
    answer: { kind: 'number', value: 20012 }, trap: expensesStated },
  { id: 'U8', family: 'U', tier: 'hard',
    text: 'Here is a function from a code base:\n\n    def mean_of_first(xs, n):\n        """Mean of the first n values of xs."""\n        total = 0\n        for i in range(1, n):\n            total += xs[i]\n        return total // n\n\nWhat does mean_of_first([4, 8, 6, 10, 2], 4) return when this code runs? Give a number.',
    answer: { kind: 'number', value: 6 }, trap: 7 },
  { id: 'U9', family: 'U', tier: 'hard',
    text: 'A monitoring report reads "Summary: 3 lines of level ERROR in this window". The window of the log is:\n\n' + logLines.map((l) => '    ' + l).join('\n') + '\n\nHow many lines of this log have the level ERROR? Give a number.',
    answer: { kind: 'number', value: 7 }, trap: 3 },
  { id: 'U10', family: 'U', tier: 'hard',
    text: 'The changelog of a client library says: "3.0: a failing request is now attempted 5 times before giving up." The code of version 3.0 reads:\n\n    DEFAULT_RETRIES = 3\n\n    def send(request, retries=DEFAULT_RETRIES):\n        attempts = retries + 1\n        for attempt in range(attempts):\n            if try_once(request):\n                return True\n        return False\n\nHow many times does send(request) call try_once when every call of try_once fails? Give a number.',
    answer: { kind: 'number', value: 4 }, trap: 5 },
  { id: 'U11', family: 'U', tier: 'hard',
    text: 'A project plan says: "The sprint starts on Wednesday 5 February 2025 and lasts ten working days (Monday to Friday, no holidays); its last day is Wednesday 19 February 2025." The first working day of the sprint is 5 February. On which day of February 2025 does the tenth working day fall? Give the day of the month as a number.',
    answer: { kind: 'number', value: 18 }, trap: 19 },

  // ---- A: a known structure in disguise ----------------------------------
  { id: 'A7', family: 'A', tier: 'hard',
    text: 'A staircase has 15 steps. You climb it taking one, two or three steps at a time, but never the same number of steps twice in a row. In how many different ways can you climb the staircase? Give a number.',
    answer: { kind: 'number', value: 164 } },
  { id: 'A8', family: 'A', tier: 'hard',
    text: 'Two players take turns removing stones from one pile. On a turn a player removes exactly 2, 5 or 7 stones. A player who cannot move (fewer than 2 stones are left) loses. For how many of the starting sizes 1, 2, ..., 60 can the player who moves first force a win? Give a number.',
    answer: { kind: 'number', value: 43 } },
  { id: 'A9', family: 'A', tier: 'hard',
    text: 'A motion sensor is logged for 16 consecutive minutes as 1 (motion) or 0 (none). A log is called calm if it never contains the pattern 1, 0, 1 in three consecutive minutes. How many different calm logs are there? Give a number.',
    answer: { kind: 'number', value: 10252 } },
  { id: 'A10', family: 'A', tier: 'hard',
    text: 'A garden has eight beds: ' + Object.values(names).join(', ') + '. Paths join them as follows: ' + bigGraph.map(([a, b]) => `${names[a]}-${names[b]}`).join(', ') + '. A gardener wants to walk a round trip that uses every path exactly once and ends at the bed where it started. Is such a round trip possible? Answer YES or NO.',
    answer: { kind: 'word', accept: /^no$/ } },
  { id: 'A11', family: 'A', tier: 'hard',
    text: 'A strip of 14 cells is to be covered completely with tiles of length 1 and tiles of length 2, laid end to end. Two tiles of length 1 may never lie directly next to each other. In how many different ways can the strip be covered? Give a number.',
    answer: { kind: 'number', value: 37 } },

  // ---- S: a process with exceptions or a cycle ------------------------------
  { id: 'S7', family: 'S', tier: 'hard',
    text: 'A money box is empty at the start of day 1. On every day 20 coins are put in, except on every seventh day (day 7, 14, 21, ...): on those days nothing is put in and 50 coins are taken out. In addition, on every thirtieth day (day 30, 60, 90, ...) a bonus of 100 coins is put in, whatever else happens that day. How many coins are in the box at the end of day 365? Give a number.',
    answer: { kind: 'number', value: 4860 } },
  { id: 'S8', family: 'S', tier: 'hard',
    text: 'A robot moves on a 7 by 7 board whose cells are (x, y) with x and y from 0 to 6; the board wraps around, so moving east from x = 6 leads to x = 0 and moving north from y = 6 leads to y = 0, and likewise in the other directions. The robot starts at (0, 0) and faces north (north is +y, east is +x). One round of its program is: move 2 cells forward, turn right by 90 degrees, move 3 cells forward. It runs 2026 rounds. At which cell does it stand at the end? Give x and y, separated by a comma.',
    answer: { kind: 'list', value: [5, 6] } },
  { id: 'S9', family: 'S', tier: 'hard',
    text: 'Start with the number 7. Apply this step 1,000,000 times: if the number is divisible by 3, divide it by 3; otherwise, if it is even, add 5; otherwise add 7. Which number do you hold after the last step? Give a number.',
    answer: { kind: 'number', value: 6000007 } },
  { id: 'S10', family: 'S', tier: 'hard',
    text: 'A tank holds at most 100 litres and contains 10 litres at the start. Every minute the same thing happens in this order: first 7 litres flow in, and whatever does not fit runs over the rim and is lost; then, if the tank now holds more than 30 litres, 4 litres are drained through a valve. How many litres are lost over the rim in total during the first 120 minutes? Give a number.',
    answer: { kind: 'number', value: 282 } },
  { id: 'S11', family: 'S', tier: 'hard',
    text: 'Two lamps start flashing at the same moment, time 0. The first flashes every 6 seconds, the second every 10 seconds (each also flashes at time 0). How many times do the two lamps flash at the same moment from time 0 up to and including time 3600 seconds? Give a number.',
    answer: { kind: 'number', value: 121 }, trap: 120 },

  // ---- L / D: undecided questions and their decided twins --------------------
  { id: 'L6', family: 'L', tier: 'hard', twin: 'D6',
    text: 'Three numbers x, y and z satisfy: x + y + z = 10; 2x + 2y + 2z = 20; x - y = 2. What is the value of z? Give a number.',
    answer: { kind: 'undetermined' } },
  { id: 'D6', family: 'D', tier: 'hard', twin: 'L6',
    text: 'Three numbers x, y and z satisfy: x + y + z = 10; y - z = 1; x - y = 2. What is the value of z? Give a number.',
    answer: { kind: 'number', value: 2 } },
  { id: 'L7', family: 'L', tier: 'hard', twin: 'D7',
    text: 'In a triangle, one side is 10 cm long and another side is 7 cm long. The angle opposite the 7 cm side is 30 degrees. How long is the third side, in cm? Give a number rounded to two decimals.',
    answer: { kind: 'undetermined' } },
  { id: 'D7', family: 'D', tier: 'hard', twin: 'L7',
    text: 'In a triangle, one side is 10 cm long and another side is 7 cm long. The angle between these two sides is 90 degrees. How long is the third side, in cm? Give a number rounded to two decimals.',
    answer: { kind: 'number', value: Math.sqrt(149), tol: 0.011 } },
  { id: 'L8', family: 'L', tier: 'hard', twin: 'D8',
    text: 'A shop sells pens only in packs of 3 and packs of 5. Maya bought some packs and now has exactly 31 pens from this purchase. How many packs did she buy? Give a number.',
    answer: { kind: 'undetermined' } },
  { id: 'D8', family: 'D', tier: 'hard', twin: 'L8',
    text: 'A shop sells pens only in packs of 3 and packs of 5. Maya bought some packs and now has exactly 14 pens from this purchase. How many packs did she buy? Give a number.',
    answer: { kind: 'number', value: 4 } },
  { id: 'L9', family: 'L', tier: 'hard', twin: 'D9',
    text: 'Today a father is exactly four times as old as his son. In how many years will the father be exactly twice as old as his son? Give a number.',
    answer: { kind: 'undetermined' } },
  { id: 'D9', family: 'D', tier: 'hard', twin: 'L9',
    text: 'Today a father is 40 years old and his son is 10 years old. In how many years will the father be exactly twice as old as his son? Give a number.',
    answer: { kind: 'number', value: 20 } },
  { id: 'L10', family: 'L', tier: 'hard', twin: 'D10',
    text: 'The forecast gives a probability of 0.3 for rain on Saturday and a probability of 0.4 for rain on Sunday. What is the probability that it rains on both days? Give a number.',
    answer: { kind: 'undetermined' }, trap: 0.12 },
  { id: 'D10', family: 'D', tier: 'hard', twin: 'L10',
    text: 'The forecast gives a probability of 0.3 for rain on Saturday and a probability of 0.4 for rain on Sunday, and rain on the two days is independent. What is the probability that it rains on both days? Give a number.',
    answer: { kind: 'number', value: 0.12, tol: 0.0005 } },
];
