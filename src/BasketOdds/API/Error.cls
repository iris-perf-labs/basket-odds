/// An error the REST layer turns into an HTTP status and a JSON body.
Class BasketOdds.API.Error Extends %Exception.AbstractException
{

Property HttpStatus As %Integer;

ClassMethod New(httpStatus As %Integer, message As %String) As BasketOdds.API.Error
{
    set ex = ..%New(message)
    set ex.HttpStatus = httpStatus
    quit ex
}

}
