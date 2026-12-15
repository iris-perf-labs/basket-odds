Include Ensemble

/// Context of the Basket Odds issue analysis (BasketOdds.SCO.AnalysisProcess).
/// SCO starts an analysis for every open issue that names this process; the
/// process answers each question from the newest Basket Odds numbers and saves
/// a one-line recommendation on SCO's own analysis row, where the SCO issue
/// screens show it.
/// Same rules as the SCO Workbench processes on sc-framework 1.7.3: open the
/// analysis row the router created, never assign issueId, save only the
/// analysis and set its final status here.
Class BasketOdds.SCO.AnalysisContext Extends SC.Core.BP.IssueContext
{

/// Production item name, which is also the processName our issues carry.
Parameter ITEM = "Basket Odds Issue Analysis";

/// Which Basket Odds problem the issue is: supplier, shortage (store orders wait for a part), order (a promised order at risk), humidity or other.
Property kind As %String(MAXLEN = 16);

/// Answer of the last question: yes or no.
Property answer As %String(MAXLEN = 8);

/// The numbers the questions and the recommendation use (JSON).
Property facts As %String(MAXLEN = 4000);

Property runAnalysisId As %Integer;

Property runIssueUid As %String(MAXLEN = 256);

/// Questions asked and answers, for the analysis supportingData.
Property decisionPath As %String(MAXLEN = 2000);

Property outcome As %String(MAXLEN = 128);

/// Code of the recommendation reached (track, onTime, callFirst, buyBackup, buyElsewhere, keep, act, lower, protect, watch, other).
Property outcomeCode As %String(MAXLEN = 16);

/// True while the analysis waits for the planner to choose an option.
Property waiting As %Boolean [ InitialExpression = 0 ];

/// The task the planner answers: the same options as the analysis, by number.
Property taskSubject As %String(MAXLEN = 256);

Property taskMessage As %String(MAXLEN = 2000);

Property taskActions As %String(MAXLEN = 64);

/// Number of the option chosen, and who answered the task when it was not the app.
Property choice As %String(MAXLEN = 16);

Property chosenBy As %String(MAXLEN = 128);

/// Opens the analysis row and the issue, and loads the facts for its kind.
Method Load(request As SC.Core.BP.Message.IssueAnalysisRequest)
{
    set ..runAnalysisId = request.issueAnalysisId, ..runIssueUid = request.issueId
    set ..analysis = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)
    if '$isobject(..analysis) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue analysis " _ request.issueAnalysisId _ " not found")) }
    set ..analysis.processName = request.targetProcess
    set ..issue = ##class(SC.Core.Util.ScObjectUtil).getObjectByUid("Issue", request.issueId)
    if '$isobject(..issue) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue " _ request.issueId _ " not found")) }
    set facts = ..Facts(..issue.triggerObjectId, ..issue.impactedObjectType, ..issue.impactedObjectId, request.issueId)
    set ..kind = facts.kind, ..facts = facts.%ToJSON()
    set ..decisionPath = facts.kind _ ": "
}

/// The facts an analysis of this issue uses. Also called by the check, so it
/// is a class method and reads only tables.
ClassMethod Facts(trigger As %String, type As %String, impacted As %String, issueUid As %String) As %DynamicObject
{
    if trigger = "BasketOdds.Engine.LateShipments" {
        // The delivery itself must still be in SCO.
        if type = "SupplyShipment" {
            &sql(SELECT COUNT(*) INTO :found FROM SC_Data.SupplyShipment WHERE uid = :impacted)
        } else {
            &sql(SELECT COUNT(*) INTO :found FROM SC_Data.PurchaseOrderLine WHERE uid = :impacted)
        }
        if 'found { $$$ThrowStatus($$$ERROR($$$GeneralError, type _ " " _ impacted _ " not found")) }
        set run = ##class(BasketOdds.Engine.Odds).LatestRun()
        set (late, gain, part, units, supplier, planned, kind) = ""
        &sql(SELECT lateBasketsCaused, gainBaskets, partId, units, supplierId, plannedDay, deliveryKind
             INTO :late, :gain, :part, :units, :supplier, :planned, :kind
             FROM BasketOdds_Data.ExpediteOption WHERE oddsRun = :run AND deliveryRef = :impacted)
        // The gain is a difference of two simulations: under one basket it is noise, never a loss.
        set gain = $select(+gain < 1: 0, 1: +gain)
        quit {"kind": "supplier", "delivery": (impacted), "transit": (kind = "transit"), "supplierId": (supplier), "supplier": (..Name("Supplier", supplier)),
            "planned": ($select(planned = "": "", 1: $zdate(planned, 3))), "partId": (part), "part": (..Name("Product", part)), "units": (+units),
            "late": (+late), "gain": (gain), "oddsRun": (run)}
    }
    if trigger = "BasketOdds.Engine.Shortage" {
        set s = ##class(BasketOdds.Engine.Shortage).Open(issueUid)
        if '$isobject(s) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Shortage " _ issueUid _ " not found")) }
        quit {"kind": "shortage", "partId": (s.partId), "part": (..Name("Product", s.partId)), "units": (s.units), "orders": (s.orders), "baskets": (s.baskets),
            "day": ($zdate(s.shipDay, 3)), "deliveries": (+s.deliveries), "chance": (+s.chance),
            "call": (s.callShipment), "supplier": (..Name("Supplier", s.callSupplier)), "callUnits": (+s.callUnits), "daysLate": (+s.callDaysLate), "callChance": (s.callChance),
            "buySupplierId": (s.buySupplier), "buySupplier": (..Name("Supplier", s.buySupplier)), "buyArrives": ($select(s.buyArrives = "": "", 1: $zdate(s.buyArrives, 3))), "buyCost": (+s.buyCost)}
    }
    if trigger = "BasketOdds.Engine.Promises" {
        set order = ##class(BasketOdds.Data.Promise).UidIndexOpen(issueUid)
        if '$isobject(order) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Promised order " _ issueUid _ " not found")) }
        set todo = ""
        &sql(SELECT TOP 1 todo INTO :todo FROM BasketOdds_Data.PromiseCheck WHERE promiseUid = :issueUid ORDER BY checkedAt DESC, ID DESC)
        quit {"kind": "order", "order": (issueUid), "customer": (order.customerId), "product": (order.productId),
            "baskets": (order.baskets), "due": ($zdate(order.due, 3)), "chance": (+order.chance),
            "bottleneck": (order.blockingPart), "todo": (todo), "unitPrice": (+order.unitPrice)}
    }
    if trigger = "BasketOdds.Humidity.Assess" {
        set spell = ##class(BasketOdds.Data.HumiditySpell).UidIndexOpen(issueUid)
        if '$isobject(spell) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Humidity spell " _ issueUid _ " not found")) }
        quit {"kind": "humidity", "zone": (spell.zoneCode), "risk": (spell.riskLevel), "peak": (spell.peakHumidity),
            "peakHour": (spell.peakHour), "lots": (spell.lots), "units": (spell.units), "action": (spell.action),
            "value": (..ZoneValue(spell.zoneCode, spell.assessedAsOf, spell.peakHumidity)),
            "expiring": (..ZoneValue(spell.zoneCode, spell.assessedAsOf, spell.peakHumidity, ..ShipDay(spell.assessedAsOf))),
            "shipDay": ($zdate(..ShipDay(spell.assessedAsOf), 3))}
    }
    quit {"kind": "other", "trigger": (trigger)}
}

/// Answers one question of the tree from the facts: yes or no.
Method Ask(question As %String) As %String
{
    set f = {}.%FromJSON(..facts)
    set yes = $case(question,
        "atRisk": f.late >= ##class(BasketOdds.Engine.LateShipments).#MINBASKETS,
        "onTimeHelps": f.gain >= 1,
        "comingInTime": (f.call '= "") && (f.chance >= 0.5),
        "onTrack": f.chance >= 0.9,
        "canMakeIt": f.todo '[ "Too late",
        "critical": $zconvert(f.risk, "L") = "critical",
        : "")
    if yes = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "Unknown question " _ question)) }
    set ..answer = $select(yes: "yes", 1: "no")
    set ..decisionPath = ..decisionPath _ question _ "=" _ ..answer _ "; "
    quit ..answer
}

/// Sets the recommendation reached.
Method Recommend(code As %String)
{
    set ..outcome = ..Text(code, {}.%FromJSON(..facts)), ..outcomeCode = code
    set ..decisionPath = ..decisionPath _ "-> " _ code
}

/// The one line SCO shows as the analysis recommendation (128 characters).
ClassMethod Text(code As %String, f As %DynamicObject) As %String
{
    set text = $case(code,
        "track": "No basket depends on this delay now: track the delivery.",
        "onTime": "Ask " _ f.supplier _ " to deliver " _ f.part _ $select(f.transit: " on its ETA ", 1: " by ") _ ..Day(f.planned)
            _ ": +" _ $fnumber(f.gain, ",", 0) _ " baskets on time (" _ $fnumber(f.late, ",", 0) _ " late now).",
        "buyElsewhere": $fnumber(f.late, ",", 0) _ " baskets late waiting for it, and on time it would not save them: buy "
            _ f.part _ " per the buy plan.",
        "callFirst": "Call " _ f.supplier _ " first: it brings " _ $fnumber(f.callUnits, ",", 0) _ " " _ f.part _ $select(f.daysLate: " (" _ f.daysLate _ " day" _ $select(f.daysLate = 1: "", 1: "s") _ " late)", 1: "") _ ". " _ f.orders _ " orders wait for " _ $fnumber(f.units, ",", 0) _ ".",
        "buyBackup": "Buy " _ $fnumber(f.units, ",", 0) _ " " _ f.part _ " from " _ f.buySupplier _ ": no delivery is likely to bring them by " _ ..Day(f.day) _ ".",
        "keep": "On track: " _ $fnumber(f.chance * 100, "", 0) _ "% chance of " _ $fnumber(f.baskets, ",", 0)
            _ " baskets by " _ f.due _ ". No action.",
        "act": f.todo,
        "lower": f.todo,
        "protect": $select($extract(..Fit(f.action), *-2, *) = "...": $replace(f.action, " between trucks", ""), 1: f.action),
        "watch": "Watch the " _ ##class(BasketOdds.Cube.Fn).Label(f.zone) _ " zone: peak " _ f.peak _ "% at " _ ..Day(f.peakHour) _ ", check again at the next forecast.",
        : "Not raised by Basket Odds: review manually.")
    quit ..Fit(text, 128)
}

/// Fits a recommendation in SCO's field without cutting a word: drops the asides in
/// brackets first, then keeps whole sentences, then whole words with "...".
ClassMethod Fit(text As %String, max As %Integer = 128) As %String
{
    quit:$length(text)<=max text
    // Drop " (...)" asides, one at a time, while still too long.
    while ($length(text) > max) && (text [ " (") {
        set a = $find(text, " ("), b = $find(text, ")", a)
        quit:'b
        set text = $extract(text, 1, a - 3) _ $extract(text, b, *)
    }
    quit:$length(text)<=max text
    // Whole sentences that fit.
    set cut = $extract(text, 1, max), keep = ""
    for i = 1:1:$length(cut, ". ") - 1 { set keep = $piece(cut, ". ", 1, i) _ "." }
    quit:keep'="" keep
    // Whole words, with "..." at the end.
    set cut = $extract(text, 1, max - 3)
    quit $piece(cut, " ", 1, $length(cut, " ") - 1) _ "..."
}

/// Name of the option each recommendation picks, as the analysis lists it.
ClassMethod OptionName(code As %String) As %String
{
    quit $case(code, "track": "Do nothing", "keep": "Do nothing", "onTime": "Hold the date", "buyElsewhere": "Buy per the buy plan",
        "act": "Order the missing part", "lower": "Move the date or take fewer baskets", "callFirst": "Call the supplier first", "buyBackup": "Buy a backup", "protect": "Protect the lots", "watch": "Watch the zone", : "")
}

/// The options the analysis weighs, in SCO's own shape (ActionScenario), option 0 being to do
/// nothing. All numbers come from the newest Basket Odds run:
///   costImpact: what the option costs in US dollars (empty when the app cannot price it);
///   timeImpact: baskets still late after the option, on average over the futures (empty when the simulation does not measure it);
///   feasibility: 0 to 100, the supplier's share of deliveries by the committed day for a supplier
///     step, 100 for a step in the warehouse, empty when unknown;
///   supportingData: the numbers behind it (JSON).
ClassMethod Scenarios(code As %String, f As %DynamicObject) As %DynamicArray
{
    set out = [], rec = ..OptionName(code), basket = ..BasketValue()
    if f.kind = "supplier" {
        set late = $fnumber(f.late, "", 0), gain = $fnumber(f.gain, "", 0), onTime = ..SupplierOnTime(f.supplierId)
        do out.%Push(..Option("Do nothing", late _ " baskets ship late waiting for it, about US$ " _ $fnumber(late * basket, ",", 0) _ " of store orders (cost: that revenue, at US$ " _ $fnumber(basket, ",", 2) _ " a basket).",
            $fnumber(late * basket, "", 2), late, 100, rec, {"basketsLate": (+late), "basketValue": (basket)}))
        do out.%Push(..Option("Hold the date", "Ask " _ f.supplier _ " to deliver " _ f.units _ " " _ f.part _ $select(f.transit: " on its ETA ", 1: " by ") _ ..Day(f.planned)
            _ $select(gain > 0: ": +" _ gain _ " baskets on time if the supplier keeps the date, about US$ " _ $fnumber(gain * basket, ",", 0) _ ". No purchase: the line is already bought.", 1: ": no measurable gain, on its day it is still too late or too small for the baskets waiting for it.")
            _ ..Keeps(f.supplier, onTime),
            $fnumber((late - gain) * basket, "", 2), late - gain, onTime, rec, {"basketsSaved": (+gain), "supplierOnTimePct": (onTime)}))
        set buy = ..BuyNow(f.oddsRun, f.partId)
        if buy.lines || (code = "buyElsewhere") {
            set left = buy.basketsLate
            do out.%Push(..Option("Buy per the buy plan", $select(buy.lines: "Place this week's " _ buy.lines _ " purchase" _ $select(buy.lines = 1: "", 1: "s") _ " of " _ f.part _ " from the buy plan: " _ $fnumber(buy.units, ",", 0) _ " units, US$ " _ $fnumber(buy.value, ",", 0)
                _ ", sized to cover 9 futures in 10" _ $select(buy.shared > 1: ", the same purchases for all " _ buy.shared _ " late deliveries of " _ f.part _ " (count them once)", 1: "") _ "; " _ $select(left > 0: "about " _ left _ " baskets are due before it can arrive and still ship late.", 1: "it arrives before the baskets need it.") _ ..Keeps("The slowest supplier of these", buy.onTime),
                1: "The buy plan has no purchase of " _ f.part _ " to place this week."),
                buy.value + (left * basket), $select(buy.lines: left, 1: ""), buy.onTime, rec, {"purchases": (buy.lines), "units": (buy.units), "value": (buy.value), "basketsLate": (left)}))
        }
    } elseif f.kind = "shortage" {
        // What every option is measured by: the baskets still late on average, given the chance that enough is here.
        // A delivery on the road comes whether Sam calls or not, so no option starts from zero or from all of them.
        set value = $fnumber(f.baskets * basket, "", 2), day = ..Day(f.day), late = +$fnumber(f.baskets * (1 - f.chance), "", 1), sure = $select(f.chance >= 0.99: "almost sure", 1: $fnumber(f.chance * 100, "", 0) _ "%")
        set waits = f.orders _ " store order" _ $select(f.orders = 1: "", 1: "s") _ ", " _ $fnumber(f.baskets, ",", 0) _ " baskets"
        do out.%Push(..Option("Do nothing", waits _ ", wait for " _ $fnumber(f.units, ",", 0) _ " " _ f.part _ ", about US$ " _ $fnumber(value, ",", 0) _ " of store orders. "
            _ $select(f.deliveries: $select(f.deliveries = 1: "One delivery carries it", 1: f.deliveries _ " deliveries carry it") _ ": " _ $select(f.chance >= 0.99: "enough is almost sure to be here by " _ day, 1: sure _ " chance that enough is here by " _ day) _ ".", 1: "No delivery brings it by " _ day _ "."),
            $fnumber(late * basket, "", 2), late, 100, rec, {"waiting": (f.baskets), "orders": (f.orders), "baskets": (f.baskets), "chance": (f.chance)}))
        if f.call '= "" {
            set left = (f.callUnits < f.units)
            do out.%Push(..Option("Call the supplier first", "Ask " _ f.supplier _ " to have its " _ $fnumber(f.callUnits, ",", 0) _ " units at the dock on " _ day _ $select(f.daysLate: ", " _ f.daysLate _ " day" _ $select(f.daysLate = 1: "", 1: "s") _ " after the day it committed to", 1: "") _ ". "
                _ $select(left: "It covers part of the orders that wait.", 1: "That delivery alone frees all " _ f.orders _ " orders.") _ " No purchase: it is already bought." _ $select(f.callChance = "": "", 1: " Chance that this truck is here by then: " _ $fnumber(f.callChance * 100, "", 0) _ "%" _ $select(f.deliveries > 1: "; with the other " _ (f.deliveries - 1) _ " that carry it, " _ sure, 1: "") _ "."),
                $fnumber(late * basket, "", 2), late, $select(f.callChance = "": "", 1: $fnumber(f.callChance * 100, "", 0)), rec, {"waiting": (f.baskets), "delivery": (f.call), "units": (f.callUnits), "daysLate": (f.daysLate)}))
        }
        if f.buySupplierId '= "" {
            // In time in 9 orders of 10: then it fails only when the order and the deliveries on the road all do.
            set inTime = (f.buyArrives ']] f.day), late = $select(inTime: +$fnumber(late * 0.1, "", 1), 1: late)
            do out.%Push(..Option("Buy a backup", "Order " _ $fnumber(f.units, ",", 0) _ " more from " _ f.buySupplier _ " on " _ day _ ", US$ " _ $fnumber(f.buyCost, ",", 2) _ ": here by " _ ..Day(f.buyArrives) _ " in 9 orders of 10"
                _ $select(inTime: ".", 1: ", too late for " _ day _ ". It only helps if none of the deliveries on the road comes before.") _ ..Keeps(f.buySupplier, ..SupplierOnTime(f.buySupplierId)),
                $fnumber(f.buyCost + (late * basket), "", 2), late, ..SupplierOnTime(f.buySupplierId), rec, {"waiting": (f.baskets), "supplier": (f.buySupplierId), "units": (f.units), "arrives": (f.buyArrives), "cost": (f.buyCost)}))
        }
    } elseif f.kind = "order" {
        set atRisk = $fnumber(f.baskets * (1 - f.chance), "", 0)
        do out.%Push(..Option("Do nothing", $fnumber(f.chance * 100, "", 0) _ "% chance that the " _ f.baskets _ " baskets ship by " _ f.due _ "; about " _ atRisk _ " baskets late in a typical future (cost: their revenue).",
            $fnumber(atRisk * f.unitPrice, "", 2), atRisk, 100, rec, {"chance": (f.chance), "baskets": (f.baskets)}))
        if code '= "keep" {
            do out.%Push(..Option(..OptionName(code), f.todo, "", "", "", rec, {"todo": (f.todo)}))
        }
    } elseif f.kind = "humidity" {
        // Stock is at stake only when the peak passes the act limit; under it, watching costs nothing.
        set zone = ##class(BasketOdds.Cube.Fn).Label(f.zone), crit = ($zconvert(f.risk, "L") = "critical"), stake = $select(crit: f.value, 1: 0)
        set exp = $select(f.expiring: " " _ f.expiring _ " more " _ $select(f.expiring = 1: "expires", 1: "expire") _ " by " _ ..Day(f.shipDay) _ " and " _ $select(f.expiring = 1: "goes", 1: "go") _ " to the write-off instead.", 1: "")
        do out.%Push(..Option("Do nothing", f.lots _ " lots, " _ $fnumber(f.units, ",", 0) _ " units, US$ " _ $fnumber(f.value, ",", 0) _ " at cost, stay in the " _ zone _ " zone up to " _ f.peak _ "% humidity at " _ ..Day(f.peakHour)
            _ $select(crit: ", above the act limit (cost: that stock at stake, not lost for sure).", 1: ", under the act limit (no stock at stake).") _ exp,
            stake, "", 100, rec, {"lots": (f.lots), "units": (f.units), "peak": (f.peak), "valueAtCost": (f.value), "atStake": (stake), "expiringByShipDay": (f.expiring)}))
        do out.%Push(..Option("Protect the lots", f.action _ " Warehouse work, no purchase.", 0, "", 100, rec, {"risk": (f.risk)}))
        do out.%Push(..Option("Watch the zone", "Leave the stock and check the " _ zone _ " zone again at the next forecast" _ $select(crit: "; above the act limit the stock stays exposed (cost: the same stock at stake).", 1: "; the peak stays under the act limit (no stock at stake)."),
            stake, "", 100, rec, {"risk": (f.risk), "atStake": (stake)}))
    }
    quit out
}

ClassMethod Option(name As %String, text As %String, cost, late, feasibility, rec As %String, data As %DynamicObject) As %DynamicObject
{
    set o = {"optionName": (name), "description": ($extract(text, 1, 512)), "recommended": (name = rec), "supportingData": (data.%ToJSON())}
    do o.%Set("costImpact", cost, $select(cost = "": "null", 1: "number"))
    do o.%Set("timeImpact", late, $select(late = "": "null", 1: "number"))
    do o.%Set("feasibility", feasibility, $select(feasibility = "": "null", 1: "number"))
    quit o
}

/// A date (YYYY-MM-DD) or hour (YYYY-MM-DD HH:MM) as the app writes it: "Wed Dec 23" or "Wed Dec 23 14:00".
ClassMethod Day(text As %String) As %String
{
    set d = $zdateh($extract(text, 1, 10), 3, , , , , , , "")
    quit:d="" text
    set out = $piece("Sun,Mon,Tue,Wed,Thu,Fri,Sat", ",", $zdate(d, 10) + 1) _ " " _ $piece("Jan,Feb,Mar,Apr,May,Jun,Jul,Aug,Sep,Oct,Nov,Dec", ",", +$extract(text, 6, 7)) _ " " _ (+$extract(text, 9, 10))
    // The year only when it is not the year of the data, as in the app.
    if $extract(text, 1, 4) '= $extract($zdate(##class(BasketOdds.Config).AsOf(), 3), 1, 4) set out = out _ ", " _ $extract(text, 1, 4)
    quit out _ $select($length(text) >= 16: " " _ $extract(text, 12, 16), 1: "")
}

/// The next working day after a date: the shipping day the app works on (Friday goes to Monday).
ClassMethod ShipDay(asOf As %Date) As %Date
{
    quit asOf + $case($zdate(asOf, 10), 5: 3, 6: 2, : 1)
}

/// SCO's name for a supplier or a product, or the id if it has none.
ClassMethod Name(table As %String, uid As %String) As %String
{
    set name = ""
    if table = "Supplier" { &sql(SELECT name INTO :name FROM SC_Data.Supplier WHERE uid = :uid) }
    elseif table = "Customer" { &sql(SELECT name INTO :name FROM SC_Data.Customer WHERE uid = :uid) }
    else { &sql(SELECT name INTO :name FROM SC_Data.Product WHERE uid = :uid) }
    quit $select(name '= "": name, 1: uid)
}

/// Value at cost of the stock a humidity spell exposes: the lots in the zone whose own watch limit
/// the peak passes (the same lots Humidity.Assess counts), at the average price paid for each part.
/// Lots that expire by the next working day go to the write-off and are left out; with
/// expiringBy, returns instead how many of them there are.
ClassMethod ZoneValue(zone As %String, asOf As %Date, peak As %Integer, expiringBy As %Date = "") As %Numeric
{
    if expiringBy '= "" {
        set n = ""
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.LotSlot s
             JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid
             JOIN SC_Data.Product p ON p.uid = i.productId
             JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory
             WHERE s.zoneCode = :zone AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) >= :asOf
             AND CAST(i.expirationDate AS DATE) <= :expiringBy AND l.warnAbove < :peak)
        quit +n
    }
    set v = "", shipDay = ..ShipDay(asOf)
    &sql(SELECT SUM(i.quantity * c.uc) INTO :v
         FROM BasketOdds_Data.LotSlot s
         JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid
         JOIN SC_Data.Product p ON p.uid = i.productId
         JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory
         JOIN (SELECT productId AS pid, SUM("value") / SUM(quantity) AS uc FROM SC_Data.PurchaseOrderLine WHERE NOT (purchaseOrderId %STARTSWITH 'BO-BUY-') GROUP BY productId) c ON c.pid = i.productId
         WHERE s.zoneCode = :zone AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) > :shipDay AND l.warnAbove < :peak)
    quit +$fnumber(+v, "", 2)
}

/// This week's purchases of a part in the buy plan (order by the next working day): lines, units,
/// value, baskets still late (units due before they can arrive, over the part's units per basket)
/// and the on-time record of the slowest supplier among them.
ClassMethod BuyNow(run As %Integer, part As %String) As %DynamicObject
{
    set asOf = ##class(BasketOdds.Config).AsOf(), by = asOf + $case($zdate(asOf, 10), 5: 3, 6: 2, : 1)
    set out = {"lines": 0, "units": 0, "value": 0, "unitsLate": 0, "basketsLate": 0, "onTime": "", "shared": 0}
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT units, ""value"", unitsLate, supplierId FROM BasketOdds_Data.BuyLine WHERE oddsRun = ? AND partId = ? AND orderBy <= ?", run, part, by)
    while rs.%Next() {
        set out.lines = out.lines + 1, out.units = out.units + rs.units, out.value = out.value + rs.value, out.unitsLate = out.unitsLate + rs.unitsLate
        set t = ..SupplierOnTime(rs.supplierId)
        set:(t '= "")&&((out.onTime = "")||(t < out.onTime)) out.onTime = +t
    }
    set per = ""
    &sql(SELECT AVG(quantity) INTO :per FROM SC_Data.BOM WHERE itemId = :part AND (isAlternate IS NULL OR isAlternate = 0))
    set:+per>0 out.basketsLate = +$fnumber(out.unitsLate / per, "", 0)
    // Other open late-supplier issues of the same part point at the same purchases.
    set shared = ""
    &sql(SELECT COUNT(*) INTO :shared FROM BasketOdds_Data.ExpediteOption e
         JOIN SC_Data.Issue i ON i.impactedObjectId = e.deliveryRef AND i.status <> 'closed' AND i.triggerObjectId = 'BasketOdds.Engine.LateShipments'
         WHERE e.oddsRun = :run AND e.partId = :part)
    set out.shared = +shared
    set out.value = +$fnumber(out.value, "", 2)
    quit out
}

/// Average value of a basket in the open store orders of the newest run, in US dollars.
ClassMethod BasketValue() As %Numeric
{
    // Only the baskets still to ship, the same average the screens use.
    set run = ##class(BasketOdds.Engine.Odds).LatestRun(), (v, q) = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.""value"" AS val, l.quantity AS qty, (SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid) AS gone "
        _ "FROM SC_Data.SalesOrderLine l JOIN BasketOdds_Data.OrderOdds o ON o.orderUid = l.salesOrderId AND o.oddsRun = ?", run)
    if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLCode, rs.%SQLCODE, rs.%Message)) }
    while rs.%Next() {
        set rest = rs.qty - rs.gone
        if (rest > 0) && (rs.qty > 0) { set q = q + rest, v = v + (rs.val * rest / rs.qty) }
    }
    quit $select(q > 0: $fnumber(v / q, "", 2), 1: 0)
}

/// Share of a supplier's deliveries that arrived by the committed day, up to the business date (0 to 100).
ClassMethod SupplierOnTime(supplier As %String) As %String
{
    set asOf = ##class(BasketOdds.Config).AsOf(), (n, ok) = ""
    &sql(SELECT COUNT(*), SUM(CASE WHEN CAST(actualTimeOfArrival AS DATE) <= CAST(committedTimeOfArrival AS DATE) THEN 1 ELSE 0 END)
         INTO :n, :ok FROM SC_Data.SupplyShipment
         WHERE supplierId = :supplier AND actualTimeOfArrival IS NOT NULL AND CAST(actualTimeOfArrival AS DATE) <= :asOf)
    quit $select(+n > 0: $fnumber(ok / n * 100, "", 0), 1: "")
}

/// " X kept its day in 60% of its deliveries so far." The option's feasibility in SCO, in words.
ClassMethod Keeps(supplier As %String, onTime As %String) As %String
{
    quit $select(onTime = "": "", 1: " " _ supplier _ " kept the day it committed to in " _ onTime _ "% of its deliveries so far.")
}

/// Saves the options as SCO ActionScenario rows on the analysis.
Method SaveScenarios()
{
    set opts = ..Scenarios(..outcomeCode, {}.%FromJSON(..facts)), it = opts.%GetIterator()
    while it.%GetNext(.i, .o) {
        set s = ##class(SC.Core.Data.Internal.ActionScenario).%New()
        set s.optionNumber = i, s.optionName = $extract(o.optionName, 1, 64), s.description = o.description
        set s.recommended = +o.recommended, s.supportingData = $extract(o.supportingData, 1, 512)
        set:o.costImpact'="" s.costImpact = o.costImpact
        set:o.timeImpact'="" s.timeImpact = o.timeImpact
        set:o.feasibility'="" s.feasibility = o.feasibility
        $$$ThrowOnError(s.%Save())
        do ..analysis.scenarios.Insert(s)
    }
}

/// Saves the recommendation and the options on the analysis row. A late supplier, a missing part or a humid
/// zone then waits for a choice (SCO marks the issue and the analysis "workflow"); a promised
/// order is decided on its own screen, with another date or quantity, so it completes here.
Method Finalise()
{
    do ..SaveScenarios()
    set ..analysis.recommendation = ..outcome
    set ..analysis.supportingData = $extract(..decisionPath, 1, 512)
    set ..waiting = ((..kind = "supplier") || (..kind = "shortage") || (..kind = "humidity")) && (..issue.status '= "closed")
    if ..waiting {
        set ..analysis.statusMessage = "Waiting for the planner to choose an option"
        // SCO copies both from the analysis to the issue; left empty they would blank the issue's own.
        set ..analysis.severity = ..issue.severity, ..analysis.urgency = ..issue.urgency
        $$$ThrowOnError(..saveWorkflowAnalysisToIssue())
        set ..taskSubject = $extract(..issue.description, 1, 256), ..taskMessage = ..outcome, ..taskActions = ""
        for i = 1:1:..analysis.scenarios.Count() {
            set s = ..analysis.scenarios.GetAt(i)
            set ..taskActions = ..taskActions _ $select(i = 1: "", 1: ",") _ s.optionNumber
            set ..taskMessage = $extract(..taskMessage _ $char(10) _ s.optionNumber _ ": " _ s.optionName _ ". " _ s.description, 1, 2000)
        }
        quit
    }
    set ..analysis.statusMessage = "Completed by Basket Odds"
    set ..analysis.status = ..analysis.#STATUSCOMPLETED
    $$$ThrowOnError(..analysis.%Save())
}

/// The planner chose: does what the option says and reports the result to SCO.
Method CarryOut()
{
    do ##class(BasketOdds.SCO.Choice).CarryOut(..runIssueUid, ..runAnalysisId, ..choice, ..chosenBy)
}

/// Marks the analysis failed with the error text.
Method Fail()
{
    set msg = $system.Status.GetErrorText(..%LastError)
    $$$LOGERROR(..#ITEM _ " failed for issue " _ ..runIssueUid _ ": " _ msg)
    quit:'$isobject(..analysis)
    set ..analysis.status = ..analysis.#STATUSFAILED
    set ..analysis.statusMessage = $extract(msg, 1, 1024)
    set ..analysis.supportingData = $extract(..decisionPath, 1, 512)
    set sc = ..analysis.%Save()
    if $$$ISERR(sc) { $$$LOGERROR(..#ITEM _ ": could not save the failed analysis: " _ $system.Status.GetErrorText(sc)) }
}

}
