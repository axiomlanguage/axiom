//! Fault-model primitives for a host embedding Axiom.
//!
//! No allocator or OS APIs are required. The SECDED contract assumes at most
//! two flipped bits in one protected word and a correctly executing decoder.

/// A rational probability in [0, 1], in reduced form.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Probability {
    numerator: u64,
    denominator: u64,
}

impl Probability {
    /// Returns None for a zero denominator or a ratio greater than one.
    pub fn new(numerator: u64, denominator: u64) -> Option<Self> {
        if denominator == 0 || numerator > denominator {
            return None;
        }
        let (mut a, mut b) = (denominator, numerator);
        while b != 0 {
            (a, b) = (b, a % b);
        }
        Some(Self {
            numerator: numerator / a,
            denominator: denominator / a,
        })
    }

    pub const fn ratio(self) -> (u64, u64) {
        (self.numerator, self.denominator)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum DistributionError {
    ZeroTotal,
    WeightOverflow,
}

/// A distribution over the indices of a nonempty positive-total weight table.
/// Indices whose weight is zero are never selected.
#[derive(Clone, Copy, Debug)]
pub struct Distribution<'a> {
    weights: &'a [u64],
    total: u64,
}

impl<'a> Distribution<'a> {
    pub fn new(weights: &'a [u64]) -> Result<Self, DistributionError> {
        let total = weights.iter().try_fold(0_u64, |sum, &weight| {
            sum.checked_add(weight)
                .ok_or(DistributionError::WeightOverflow)
        })?;
        if total == 0 {
            return Err(DistributionError::ZeroTotal);
        }
        Ok(Self { weights, total })
    }

    pub const fn total_weight(self) -> u64 {
        self.total
    }

    pub fn probability(self, index: usize) -> Option<Probability> {
        Probability::new(*self.weights.get(index)?, self.total)
    }

    /// Maps a ticket in [0, total_weight) to an outcome, with no RNG or side
    /// effect. Use uniformly drawn tickets for probabilistic sampling.
    pub fn outcome_for_ticket(self, mut ticket: u64) -> Option<usize> {
        if ticket >= self.total {
            return None;
        }
        for (index, &weight) in self.weights.iter().enumerate() {
            if ticket < weight {
                return Some(index);
            }
            ticket -= weight;
        }
        None
    }
}

/// 64 data bits and 8 check bits. The stable byte representation is 8
/// little-endian payload bytes followed by a check byte.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct ProtectedWord([u8; 9]);

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Integrity {
    Clean,
    Corrected,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Uncorrectable;

fn data_syndrome(data: u64) -> u8 {
    let mut result = 0;
    let mut bit = 0;
    for position in 1_u8..=71 {
        if !position.is_power_of_two() {
            if data & (1 << bit) != 0 {
                result ^= position;
            }
            bit += 1;
        }
    }
    result
}

impl ProtectedWord {
    /// Encodes a trusted word; a fault before encoding is not detectable here.
    pub fn encode(data: u64) -> Self {
        let check = data_syndrome(data);
        let parity = ((data.count_ones() + check.count_ones()) & 1) as u8;
        let [a, b, c, d, e, f, g, h] = data.to_le_bytes();
        Self([a, b, c, d, e, f, g, h, check | (parity << 7)])
    }

    pub const fn from_bytes(bytes: [u8; 9]) -> Self {
        Self(bytes)
    }

    pub const fn to_bytes(self) -> [u8; 9] {
        self.0
    }

    /// Corrects one flipped bit and rejects all two-bit flips. Three or more
    /// flips can be miscorrected or undetected. This is not authentication.
    pub fn decode(self) -> Result<(u64, Integrity), Uncorrectable> {
        let [a, b, c, d, e, f, g, h, check] = self.0;
        let data = u64::from_le_bytes([a, b, c, d, e, f, g, h]);
        let syndrome = data_syndrome(data) ^ (check & 0x7f);
        let odd_parity = (data.count_ones() + check.count_ones()) & 1 != 0;
        match (syndrome, odd_parity) {
            (0, false) => Ok((data, Integrity::Clean)),
            (0, true) => Ok((data, Integrity::Corrected)),
            (_, false) | (72..=127, true) => Err(Uncorrectable),
            (position, true) if position.is_power_of_two() => Ok((data, Integrity::Corrected)),
            (position, true) => {
                // Subtract the positions reserved for the Hamming check bits.
                let bit = (1..position).filter(|p| !p.is_power_of_two()).count();
                Ok((data ^ (1 << bit), Integrity::Corrected))
            }
        }
    }
}

/// Distinguishes corrupted input, caller constraints, and a backend failure.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum EffectError<E> {
    UncorrectableInput,
    RejectedInput,
    Backend(E),
}

/// Decode and validate a command before handing the resulting word to the
/// effect backend. The validator should be pure. The effect runs at most once
/// per call; this neither retries, rolls back, nor deduplicates across calls.
/// Other command state (target, generation, permission) is not protected by
/// this guard unless the caller protects and validates it separately.
pub fn dispatch_checked<T, E>(
    input: ProtectedWord,
    validate: impl FnOnce(u64) -> bool,
    effect: impl FnOnce(u64) -> Result<T, E>,
) -> Result<(T, Integrity), EffectError<E>> {
    let (data, integrity) = input
        .decode()
        .map_err(|_| EffectError::UncorrectableInput)?;
    if !validate(data) {
        return Err(EffectError::RejectedInput);
    }
    effect(data)
        .map(|output| (output, integrity))
        .map_err(EffectError::Backend)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flip(mut word: ProtectedWord, bit: usize) -> ProtectedWord {
        word.0[bit / 8] ^= 1 << (bit % 8);
        word
    }

    #[test]
    fn corrects_all_single_bit_patterns() {
        for data in [0, 1, u64::MAX, 1 << 63, 0x0123_4567_89ab_cdef] {
            let word = ProtectedWord::encode(data);
            assert_eq!(ProtectedWord::from_bytes(word.to_bytes()), word);
            assert_eq!(word.decode(), Ok((data, Integrity::Clean)));
            for bit in 0..72 {
                assert_eq!(flip(word, bit).decode(), Ok((data, Integrity::Corrected)));
            }
        }
    }

    #[test]
    fn rejects_all_double_bit_patterns() {
        for data in [0, u64::MAX, 0x0123_4567_89ab_cdef] {
            let word = ProtectedWord::encode(data);
            for first in 0..72 {
                for second in first + 1..72 {
                    assert_eq!(flip(flip(word, first), second).decode(), Err(Uncorrectable));
                }
            }
        }
    }

    #[test]
    fn does_not_dispatch_corrupt_or_rejected_commands() {
        let word = ProtectedWord::encode(17);
        let never = |_| -> Result<(), ()> { panic!("must not dispatch") };
        assert_eq!(
            dispatch_checked(
                flip(flip(word, 63), 67),
                |_| panic!("must not validate"),
                never
            ),
            Err(EffectError::UncorrectableInput)
        );
        assert_eq!(
            dispatch_checked(word, |value| value < 16, never),
            Err(EffectError::RejectedInput)
        );
        let mut dispatches = 0;
        assert_eq!(
            dispatch_checked(
                flip(word, 63),
                |value| value < 20,
                |value| {
                    dispatches += 1;
                    Ok::<_, ()>(value)
                }
            ),
            Ok((17, Integrity::Corrected))
        );
        assert_eq!(dispatches, 1);
        assert_eq!(
            dispatch_checked(word, |_| true, |_| Err::<(), _>("lost receipt")),
            Err(EffectError::Backend("lost receipt"))
        );
    }

    #[test]
    fn normalizes_and_validates_probabilities() {
        assert_eq!(Probability::new(2, 4).unwrap().ratio(), (1, 2));
        assert_eq!(Probability::new(0, 4).unwrap().ratio(), (0, 1));
        assert_eq!(Probability::new(4, 4).unwrap().ratio(), (1, 1));
        assert_eq!(Probability::new(0, 0), None);
        assert_eq!(Probability::new(5, 4), None);
    }

    #[test]
    fn weighted_tickets_are_exact_and_skip_zero_weight() {
        let distribution = Distribution::new(&[2, 0, 4]).unwrap();
        assert_eq!(distribution.total_weight(), 6);
        assert_eq!(distribution.probability(0).unwrap().ratio(), (1, 3));
        assert_eq!(distribution.probability(1).unwrap().ratio(), (0, 1));
        assert_eq!(distribution.probability(2).unwrap().ratio(), (2, 3));
        assert_eq!(distribution.probability(3), None);
        for (ticket, index) in [0, 0, 2, 2, 2, 2].iter().copied().enumerate() {
            assert_eq!(distribution.outcome_for_ticket(ticket as u64), Some(index));
        }
        assert_eq!(distribution.outcome_for_ticket(6), None);
        assert_eq!(
            Distribution::new(&[]).unwrap_err(),
            DistributionError::ZeroTotal
        );
        assert_eq!(
            Distribution::new(&[0, 0]).unwrap_err(),
            DistributionError::ZeroTotal
        );
        assert_eq!(
            Distribution::new(&[u64::MAX, 1]).unwrap_err(),
            DistributionError::WeightOverflow
        );
    }
}
