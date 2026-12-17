/// One backtest of the delivery odds (src/python/basketodds/backtest.py):
/// rolling cutoffs, chance to arrive by the ETA against what happened.
Class BasketOdds.Data.Backtest Extends %Persistent
{

Property asOf As %Date;

Property firstCutoff As %Date;

Property ranAt As %TimeStamp;

/// Questions asked (one per shipment in transit per cutoff).
Property points As %Integer;

Property shipments As %Integer;

Property cutoffs As %Integer;

/// Share of the questions that came true (arrived by the ETA).
Property cameTrue As %Numeric(SCALE = 3);

/// Brier score of the engine (0 is perfect).
Property brier As %Numeric(SCALE = 4);

/// Brier score of the share of on-time deliveries known on the cutoff.
Property brierBase As %Numeric(SCALE = 4);

/// Brier score when each supplier gets its own on-time share known on the cutoff.
Property brierSupplier As %Numeric(SCALE = 4);

/// Brier score of the best single number for everyone, known only afterwards.
Property brierHindsight As %Numeric(SCALE = 4);

/// 1 - brier / brierBase.
Property skill As %Numeric(SCALE = 3);

/// Reliability per band of chance, as JSON: [{from, to, points, meanChance, cameTrue}].
Property bands As %String(MAXLEN = 2000);

/// The question of the app's first sentence, as JSON: will it be here by the next working day,
/// asked for every truck on the road (overdue ones too) and for "at least one of the deliveries
/// that carry a part". {days, cutoffs, shipments, every, overdue, sure, anyOfPart}.
Property nextWorkingDay As %String(MAXLEN = 2000);

/// The test the engine never saw, as JSON: travel times learned on the middle morning of the
/// replay and frozen, the later mornings asked with them. {learnedOn, firstMorning, cutoffs,
/// questions, shipments, brier, brierSupplierShare, brierHindsight, sure, nextDaySure, anyOfPart}.
Property heldOut As %String(MAXLEN = 2000);

}
